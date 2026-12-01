import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto"
import {
  appendFileSync,
  closeSync,
  createReadStream,
  createWriteStream,
  existsSync,
  fsyncSync,
  linkSync,
  mkdtempSync,
  openSync,
  readSync,
  rmSync,
  statSync,
} from "node:fs"
import { dirname, join, resolve } from "node:path"
import { backup, DatabaseSync } from "node:sqlite"
import { pipeline } from "node:stream/promises"
import { many, one, transact } from "../server/db.ts"
import { currentSchemaVersion, schemaVersion } from "../server/migrate.ts"

const magic = Buffer.from("RPSQL01\n")
const nonceLength = 12
const tagLength = 16
const headerLength = magic.length + nonceLength

export function recoveryKey(input: string) {
  const value = input.trim()
  if (!/^[0-9a-fA-F]{64}$/.test(value)) throw new Error("Use a protected file with 32 random key bytes in hex.")
  return Buffer.from(value, "hex")
}

function verifyDatabase(path: string, restoring = false) {
  const db = new DatabaseSync(path, { readOnly: !restoring, enableForeignKeyConstraints: true })
  try {
    const version = currentSchemaVersion(db)
    const migrations = many<{ version: number }>(db, "SELECT version FROM schema_migrations ORDER BY version")
    if (
      version < 1 ||
      version > schemaVersion ||
      migrations.some((row, index) => row.version !== index + 1) ||
      one<{ integrity_check: string }>(db, "PRAGMA integrity_check")?.integrity_check !== "ok" ||
      one(db, "PRAGMA foreign_key_check") ||
      !one(db, "SELECT 1 FROM business LIMIT 1")
    ) {
      throw new Error("The recovered database failed its schema or integrity checks.")
    }
    if (restoring) {
      // Require a fresh sign-in. Keep snapshot lineage and its original cursor key.
      db.exec("PRAGMA journal_mode = DELETE")
      transact(db, () => db.exec("DELETE FROM session"))
    }
    return version
  } finally {
    db.close()
  }
}

function publish(staged: string, destination: string) {
  const file = openSync(staged, "r+")
  try {
    fsyncSync(file)
  } finally {
    closeSync(file)
  }
  // Atomic and no-clobber on the same volume, including concurrent restores.
  linkSync(staged, destination)
  if (process.platform !== "win32") {
    const directory = openSync(dirname(destination), "r")
    try {
      fsyncSync(directory)
    } finally {
      closeSync(directory)
    }
  }
}

async function exportDatabase(source: string, destination: string, key: Buffer, staging: string) {
  const snapshot = join(staging, "snapshot.sqlite")
  const live = new DatabaseSync(source, { readOnly: true })
  try {
    live.exec("PRAGMA busy_timeout = 5000")
    await backup(live, snapshot)
  } finally {
    live.close()
  }
  const version = verifyDatabase(snapshot)
  const nonce = randomBytes(nonceLength)
  const header = Buffer.concat([magic, nonce])
  const cipher = createCipheriv("aes-256-gcm", key, nonce)
  cipher.setAAD(header)
  const encrypted = join(staging, "snapshot.rpbackup")
  appendFileSync(encrypted, header, { flag: "wx", mode: 0o600 })
  await pipeline(createReadStream(snapshot), cipher, createWriteStream(encrypted, { flags: "a" }))
  appendFileSync(encrypted, cipher.getAuthTag())
  publish(encrypted, destination)
  return version
}

async function restoreDatabase(source: string, destination: string, key: Buffer, staging: string) {
  const size = statSync(source).size
  if (size <= headerLength + tagLength) throw new Error("The backup is truncated.")
  const header = Buffer.alloc(headerLength)
  const tag = Buffer.alloc(tagLength)
  const input = openSync(source, "r")
  try {
    if (
      readSync(input, header, 0, header.length, 0) !== header.length ||
      readSync(input, tag, 0, tag.length, size - tag.length) !== tag.length ||
      !header.subarray(0, magic.length).equals(magic)
    )
      throw new Error("Unsupported backup format.")
    const decipher = createDecipheriv("aes-256-gcm", key, header.subarray(magic.length))
    decipher.setAAD(header)
    decipher.setAuthTag(tag)
    const restored = join(staging, "restored.sqlite")
    await pipeline(
      createReadStream(source, { fd: input, autoClose: false, start: headerLength, end: size - tagLength - 1 }),
      decipher,
      createWriteStream(restored, { flags: "wx", mode: 0o600 }),
    )
    const version = verifyDatabase(restored, true)
    for (const suffix of ["-wal", "-shm", "-journal"]) {
      if (existsSync(destination + suffix)) throw new Error("Restore requires a clean target path.")
    }
    publish(restored, destination)
    return version
  } finally {
    closeSync(input)
  }
}

export async function recover(command: "backup" | "restore", source: string, target: string, key: Buffer) {
  const destination = resolve(target)
  if (existsSync(destination)) throw new Error("Recovery never overwrites an existing file.")
  const staging = mkdtempSync(join(dirname(destination), ".retailpulse-recovery-"))
  try {
    return await (command === "backup" ? exportDatabase : restoreDatabase)(source, destination, key, staging)
  } finally {
    rmSync(staging, { recursive: true, force: true })
  }
}
