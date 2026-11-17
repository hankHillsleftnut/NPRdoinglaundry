import type { AuthUser } from '../types/index.js';

/** Postgres: a row with this unique value already exists. */
const UNIQUE_VIOLATION = '23505';
const USER_COLUMNS = 'id, apple_user_id, email';

type UserRow = { id: string; apple_user_id: string | null; email: string | null };
type DbError = { code?: string; message: string } | null;

/** The subset of the Supabase client getOrCreateUserWith uses. */
export interface UsersClient {
  from(table: string): {
    select(columns: string): {
      eq(column: string, value: string): {
        maybeSingle(): PromiseLike<{ data: UserRow | null; error: DbError }>;
      };
    };
    insert(row: Record<string, unknown>): {
      select(columns: string): {
        single(): PromiseLike<{ data: UserRow | null; error: DbError }>;
      };
    };
    update(row: Record<string, unknown>): {
      eq(column: string, value: string): PromiseLike<{ error: DbError }>;
    };
  };
}

async function findByApple(db: UsersClient, table: string, appleUserId: string): Promise<UserRow | null> {
  const { data, error } = await db.from(table).select(USER_COLUMNS).eq('apple_user_id', appleUserId).maybeSingle();
  if (error) throw new Error(`user lookup failed (${error.code ?? 'unknown'})`);
  return data;
}

async function withEmail(db: UsersClient, table: string, row: UserRow, email?: string): Promise<AuthUser> {
  // An email from Apple replaces the stored one when it differs (Apple sends it
  // only on the first authorisation, or when the person changes it).
  if (email && email !== row.email) {
    await db.from(table).update({ email }).eq('id', row.id);
  }
  return { id: row.id, appleUserId: row.apple_user_id ?? undefined, email: email ?? row.email ?? undefined };
}

/**
 * Finds the user for an Apple subject, creating it on first sign-in.
 *
 * Race-safe: two first sign-ins at once (a double tap, a retry) both try to
 * insert; the unique index on apple_user_id lets one win, and the other reads
 * the winner instead of failing. Both callers get the same user id.
 */
export async function getOrCreateUserWith(
  db: UsersClient,
  table: string,
  appleUserId: string,
  email?: string,
): Promise<AuthUser> {
  const existing = await findByApple(db, table, appleUserId);
  if (existing) return withEmail(db, table, existing, email);

  const { data: created, error } = await db
    .from(table)
    .insert({ apple_user_id: appleUserId, email })
    .select(USER_COLUMNS)
    .single();
  if (created) return { id: created.id, appleUserId: created.apple_user_id ?? undefined, email: created.email ?? undefined };

  if (error?.code === UNIQUE_VIOLATION) {
    const winner = await findByApple(db, table, appleUserId);
    if (winner) return withEmail(db, table, winner, email);
  }
  throw new Error(`user create failed (${error?.code ?? 'unknown'})`);
}

/**
 * The account for a sign-in with Apple (BE0.4c): found by the Apple subject,
 * or created with the name and email Apple sends only on the first
 * authorisation. An existing account's name and email are never changed here.
 * Race-safe like getOrCreateUserWith; `isNew` is true only for the caller whose
 * insert created the row.
 */
export async function findOrCreateAppleAccount(
  db: UsersClient,
  table: string,
  appleUserId: string,
  profile: { email?: string; firstName?: string },
): Promise<{ userId: string; isNew: boolean }> {
  const existing = await findByApple(db, table, appleUserId);
  if (existing) return { userId: existing.id, isNew: false };

  const { data: created, error } = await db
    .from(table)
    .insert({ apple_user_id: appleUserId, email: profile.email ?? null, first_name: profile.firstName ?? null })
    .select(USER_COLUMNS)
    .single();
  if (created) return { userId: created.id, isNew: true };

  if (error?.code === UNIQUE_VIOLATION) {
    const winner = await findByApple(db, table, appleUserId);
    if (winner) return { userId: winner.id, isNew: false };
  }
  throw new Error(`user create failed (${error?.code ?? 'unknown'})`);
}

/** Google identity only: email is profile data, never an account lookup key. */
export async function findOrCreateGoogleAccount(
  db: UsersClient,
  table: string,
  googleUserId: string,
  profile: { email?: string; firstName?: string },
): Promise<{ userId: string; isNew: boolean }> {
  const find = async () => {
    const { data, error } = await db.from(table).select(USER_COLUMNS).eq('google_user_id', googleUserId).maybeSingle();
    if (error) throw new Error(`user lookup failed (${error.code ?? 'unknown'})`);
    return data;
  };
  const existing = await find();
  if (existing) return { userId: existing.id, isNew: false };
  const { data: created, error } = await db.from(table)
    .insert({ google_user_id: googleUserId, apple_user_id: null, email: profile.email ?? null, first_name: profile.firstName ?? null })
    .select(USER_COLUMNS).single();
  if (created) return { userId: created.id, isNew: true };
  if (error?.code === UNIQUE_VIOLATION) {
    const winner = await find();
    if (winner) return { userId: winner.id, isNew: false };
  }
  throw new Error(`user create failed (${error?.code ?? 'unknown'})`);
}
