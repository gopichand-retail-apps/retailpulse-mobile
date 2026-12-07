import assert from "node:assert/strict"
import { afterEach, beforeEach, describe, test } from "node:test"
import { Failure } from "../server/failure.ts"
import { bootstrapOwner } from "../server/identity/bootstrap.ts"
import { hashPassword, verifyPassword } from "../server/identity/credentials.ts"
import { addLocation, addMember, revokeGrant } from "../server/identity/directory.ts"
import { authenticate, signIn } from "../server/identity/sessions.ts"
import { createWorld, passwords, type World } from "./support/world.ts"

const fails = (status: number, code: string) => (error: unknown) =>
  error instanceof Failure && error.status === status && error.code === code

describe("identity and directory", () => {
  let world: World
  beforeEach(async () => {
    world = await createWorld()
  })
  afterEach(() => world.close())

  const bootstrap = {
    businessName: "Another Co",
    ownerLogin: "second@retailpulse.test",
    ownerName: "Second",
    password: "another-synthetic-passphrase",
    location: { code: "X1", name: "X", timeZone: "UTC", currency: "USD" },
    sourceName: "Register export",
  }

  test("first-owner bootstrap is single use and audited", async () => {
    await assert.rejects(bootstrapOwner(world.db, bootstrap, world.clock.now), fails(409, "BOOTSTRAP_CLOSED"))
    const rows = world.db.prepare("SELECT result FROM audit_event WHERE action = 'bootstrap'").all()
    assert.equal(rows.length, 1)
  })

  test("bootstrap validation names fields without echoing secrets", async () => {
    const bad = { ...bootstrap, password: "short", location: { ...bootstrap.location, timeZone: "Mars/Base" } }
    await assert.rejects(bootstrapOwner(world.db, bad, world.clock.now), (error: unknown) => {
      assert.ok(error instanceof Failure && error.code === "INVALID_INPUT")
      assert.deepEqual(error.fieldErrors?.map((entry) => entry.field).sort(), ["location.timeZone", "password"])
      assert.equal(JSON.stringify(error).includes("short"), false)
      return true
    })
  })

  test("logins are normalized and wrong passwords are refused", async () => {
    const session = await signIn(
      world.db,
      { login: "  OWNER@RetailPulse.TEST ", password: passwords.owner },
      world.clock.now,
    )
    assert.equal((await authenticate(world.db, `Bearer ${session.token}`, world.clock.now)).role, "owner")
    await assert.rejects(
      signIn(world.db, { login: "owner@retailpulse.test", password: `${passwords.owner}x` }, world.clock.now),
      fails(401, "INVALID_CREDENTIALS"),
    )
    await assert.rejects(
      async () => await authenticate(world.db, "Bearer short", world.clock.now),
      fails(401, "UNAUTHENTICATED"),
    )
  })

  test("sessions end at their absolute lifetime even when active", async () => {
    const session = await signIn(
      world.db,
      { login: "owner@retailpulse.test", password: passwords.owner },
      world.clock.now,
    )
    for (let hour = 0; hour < 23; hour++) {
      world.clock.advance(30 * 60 * 1000)
      await authenticate(world.db, `Bearer ${session.token}`, world.clock.now)
    }
    world.clock.advance(31 * 60 * 1000)
    await assert.rejects(
      async () => await authenticate(world.db, `Bearer ${session.token}`, world.clock.now),
      fails(401, "UNAUTHENTICATED"),
    )
  })

  test("directory changes are owner-only and keep identities unique", async () => {
    await assert.rejects(
      async () =>
        await addLocation(
          world.db,
          world.manager,
          { code: "S09", name: "N", timeZone: "UTC", currency: "USD" },
          world.clock.now,
        ),
      fails(403, "ROLE_FORBIDDEN"),
    )
    await assert.rejects(
      async () =>
        await addLocation(
          world.db,
          world.owner,
          { code: "S02", name: "Dup", timeZone: "UTC", currency: "USD" },
          world.clock.now,
        ),
      fails(409, "LOCATION_CODE_TAKEN"),
    )
    const member = {
      login: "manager.s01@retailpulse.test",
      displayName: "Dup",
      role: "location_manager",
      password: "synthetic-dup-passphrase",
      locationIds: [world.s01],
    }
    await assert.rejects(addMember(world.db, world.owner, member, world.clock.now), fails(409, "LOGIN_TAKEN"))
    await assert.rejects(
      addMember(
        world.db,
        world.owner,
        { ...member, login: "new@retailpulse.test", locationIds: ["00000000-0000-4000-8000-000000000000"] },
        world.clock.now,
      ),
      fails(404, "LOCATION_UNAVAILABLE"),
    )
    await revokeGrant(world.db, world.owner, world.manager.personId, world.s01, world.clock.now)
    await assert.rejects(
      async () => await revokeGrant(world.db, world.owner, world.manager.personId, world.s01, world.clock.now),
      fails(404, "GRANT_UNAVAILABLE"),
    )
  })
})

describe("password storage", () => {
  test("uses salted Argon2id and rejects malformed stored values", async () => {
    const first = await hashPassword("synthetic-passphrase")
    const second = await hashPassword("synthetic-passphrase")
    assert.match(first, /^argon2id-v1:[0-9a-f]{32}:[0-9a-f]{64}$/)
    assert.notEqual(first, second)
    assert.equal(await verifyPassword("synthetic-passphrase", first), true)
    assert.equal(await verifyPassword("synthetic-passphrase", "plain:text"), false)
    assert.equal(await verifyPassword("synthetic-passphrase", undefined), false)
  })
})
