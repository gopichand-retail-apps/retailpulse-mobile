import { argon2, createHash, randomBytes, timingSafeEqual } from "node:crypto"

export const digest = (value: string) => createHash("sha256").update(value).digest("hex")
export const newToken = () => randomBytes(32).toString("base64url")

/** Argon2id parameters; benchmark on the deployment host before raising or lowering them. */
const parameters = { memory: 65536, passes: 3, parallelism: 1, tagLength: 32 }

function derive(message: string, nonce: Buffer): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    argon2("argon2id", { message, nonce, ...parameters }, (error, key) => {
      if (error) reject(error)
      else resolve(key)
    })
  })
}

export async function hashPassword(password: string): Promise<string> {
  const salt = randomBytes(16)
  return `argon2id-v1:${salt.toString("hex")}:${(await derive(password, salt)).toString("hex")}`
}

/** Always derives once, even for unknown accounts, so response time does not reveal which logins exist. */
export async function verifyPassword(password: string, stored: string | undefined): Promise<boolean> {
  const [scheme, salt = "", key = ""] = stored?.split(":") ?? []
  const valid = scheme === "argon2id-v1" && /^[0-9a-f]{32}$/.test(salt) && /^[0-9a-f]{64}$/.test(key)
  const candidate = await derive(password, valid ? Buffer.from(salt, "hex") : Buffer.alloc(16))
  return valid && timingSafeEqual(candidate, Buffer.from(key, "hex"))
}
