export interface OAuthStateRow {
  user_id: string;
  provider_id: string;
  state_hash: string;
  code_verifier: string;
  redirect_uri: string;
  expires_at: string;
}

export interface OAuthStateStore { save(row: OAuthStateRow): Promise<void> }
export interface OAuthStateDbClient {
  from(table: string): {
    insert(row: OAuthStateRow): PromiseLike<{ error: unknown }>;
  };
}

export function supabaseOAuthStateStore(db: OAuthStateDbClient): OAuthStateStore {
  return {
    async save(row) {
      try {
        const { error } = await db.from('integration_oauth_states').insert(row);
        if (error) throw new Error('OAuth state save failed');
      } catch {
        throw new Error('OAuth state save failed');
      }
    },
  };
}
