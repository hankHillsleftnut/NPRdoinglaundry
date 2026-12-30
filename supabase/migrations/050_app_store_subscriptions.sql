-- ============================================================================
-- 050: who has paid (paywall, 29 Dec)
--
-- One row per App Store subscription, as Apple last signed it. The server
-- only ever writes what it read out of a payload with Apple's signature on it
-- (src/entitlement/verify.ts); nothing the app says about itself is stored.
--
--   original_transaction_id   Apple's id for the whole life of a subscription:
--                             renewals, upgrades and restores all share it
--   user_id                   whose account it unlocks. One subscription
--                             unlocks one account: a second account that sends
--                             the same subscription is told so, never moved to
--   expires_at, grace_until   paid up to, and Apple's billing grace after it
--   revoked_at                refunded or withdrawn by Apple
--   signed_at                 when Apple signed what is stored
--
-- Answers arrive out of order (the phone, Apple's own messages, Apple's
-- retries up to three days later), so subscription_apply ignores anything
-- signed before, or paid up to earlier than, what is already here. The same
-- message twice changes nothing.
--
-- No price, no name, no email, no card: Apple keeps those. Rows go with the
-- account (ON DELETE CASCADE).
--
-- Additive; safe to run again. Files only: never applied to production by an
-- agent. Until it is applied, GET /v2/entitlement answers "not active" and
-- "not required", so nothing changes for anyone.
-- To undo: DROP FUNCTION subscription_apply, subscription_current; DROP TABLE
-- app_store_subscriptions.
-- ============================================================================

CREATE TABLE IF NOT EXISTS app_store_subscriptions (
    original_transaction_id TEXT        NOT NULL CHECK (length(original_transaction_id) BETWEEN 1 AND 64),
    user_id                 UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    environment             TEXT        NOT NULL CHECK (environment IN ('production', 'sandbox')),
    product_id              TEXT        NOT NULL,
    in_trial                BOOLEAN     NOT NULL,
    will_renew              BOOLEAN     NOT NULL DEFAULT true,
    purchased_at            TIMESTAMPTZ NOT NULL,
    expires_at              TIMESTAMPTZ NOT NULL,
    grace_until             TIMESTAMPTZ,
    revoked_at              TIMESTAMPTZ,
    signed_at               TIMESTAMPTZ NOT NULL,
    renewal_signed_at       TIMESTAMPTZ,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (environment, original_transaction_id)
);
CREATE INDEX IF NOT EXISTS app_store_subscriptions_user_idx ON app_store_subscriptions (user_id, expires_at DESC);

ALTER TABLE app_store_subscriptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON app_store_subscriptions FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON app_store_subscriptions TO service_role;

-- 'applied'        stored
-- 'stale'          something newer is already stored; nothing changed
-- 'other_account'  this subscription unlocks another account; nothing changed
-- 'no_account'     nobody to give it to (an account since deleted, or Apple's
--                  message arrived before the phone's)
-- p_renews and p_grace are NULL when the payload did not say.
-- p_user is who sent it; NULL for Apple's own message, which belongs to whoever
-- holds it already, or to p_token. p_token is the account the app put on the
-- purchase. One made for another account is refused only while that account
-- exists: deleting a Retrospect account does not cancel the subscription, so
-- the person still paying can bring it to their new account.
-- The newest purchase wins, not the one that ends last: someone refunded a year
-- and then buying a month has bought a month. The account the newest purchase
-- names is the one it unlocks: one Apple Account can buy from two of ours.
-- Whether it renews, and the grace, come only in Apple's own messages, so they
-- keep their own clock: a phone's later copy of the purchase does not outrank them.
CREATE OR REPLACE FUNCTION subscription_apply(
    p_user UUID, p_original_id TEXT, p_environment TEXT, p_product TEXT, p_in_trial BOOLEAN,
    p_purchased TIMESTAMPTZ, p_expires TIMESTAMPTZ, p_revoked TIMESTAMPTZ, p_signed TIMESTAMPTZ, p_renews BOOLEAN, p_grace TIMESTAMPTZ, p_token UUID
) RETURNS TEXT LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  held app_store_subscriptions%ROWTYPE;
  owner UUID;
  newer BOOLEAN;
  renewal_news BOOLEAN;
BEGIN
  SELECT * INTO held FROM app_store_subscriptions WHERE environment = p_environment AND original_transaction_id = p_original_id FOR UPDATE;
  IF NOT FOUND THEN
    IF p_user IS NULL AND p_token IS NULL THEN RETURN 'no_account'; END IF;
    IF p_user IS NOT NULL AND p_token IS NOT NULL AND p_token <> p_user AND EXISTS (SELECT 1 FROM users WHERE id = p_token) THEN
      RETURN 'other_account';
    END IF;
    BEGIN
      INSERT INTO app_store_subscriptions (original_transaction_id, user_id, environment, product_id, in_trial, will_renew, purchased_at, expires_at, grace_until, revoked_at, signed_at, renewal_signed_at)
      VALUES (p_original_id, COALESCE(p_user, p_token), p_environment, p_product, p_in_trial, COALESCE(p_renews, true), p_purchased, p_expires, p_grace, p_revoked, p_signed, CASE WHEN p_renews IS NOT NULL THEN p_signed END);
      RETURN 'applied';
    EXCEPTION
      WHEN foreign_key_violation THEN RETURN 'no_account';
      -- The phone and Apple's message landed together: the other one is stored now, so compare with it.
      WHEN unique_violation THEN
        SELECT * INTO held FROM app_store_subscriptions WHERE environment = p_environment AND original_transaction_id = p_original_id FOR UPDATE;
    END;
  END IF;

  newer := p_purchased > held.purchased_at;
  owner := held.user_id;
  IF newer AND p_token IS NOT NULL AND p_token <> owner AND EXISTS (SELECT 1 FROM users WHERE id = p_token) THEN
    owner := p_token;
  END IF;
  IF p_user IS NOT NULL AND owner <> p_user THEN RETURN 'other_account'; END IF;

  renewal_news := p_renews IS NOT NULL AND (newer OR (p_purchased = held.purchased_at AND p_signed >= COALESCE(held.renewal_signed_at, '-infinity')));
  IF p_purchased < held.purchased_at OR (p_purchased = held.purchased_at AND p_signed < held.signed_at) THEN
    IF NOT renewal_news THEN RETURN 'stale'; END IF;
    UPDATE app_store_subscriptions SET will_renew = p_renews, grace_until = p_grace, renewal_signed_at = p_signed, updated_at = now()
    WHERE environment = p_environment AND original_transaction_id = p_original_id;
    RETURN 'applied';
  END IF;

  UPDATE app_store_subscriptions SET
    user_id           = owner,
    product_id        = p_product,
    in_trial          = p_in_trial,
    will_renew        = CASE WHEN renewal_news THEN p_renews WHEN newer THEN true ELSE held.will_renew END,
    grace_until       = CASE WHEN renewal_news THEN p_grace WHEN newer THEN NULL ELSE held.grace_until END,
    renewal_signed_at = CASE WHEN renewal_news THEN p_signed WHEN newer THEN NULL ELSE held.renewal_signed_at END,
    purchased_at      = p_purchased,
    expires_at        = p_expires,
    revoked_at        = p_revoked,
    signed_at         = p_signed,
    updated_at        = now()
  WHERE environment = p_environment AND original_transaction_id = p_original_id;
  RETURN 'applied';
END $$;

-- The person's best subscription, or NULL. Someone can hold two (two Apple Accounts): a live one wins.
CREATE OR REPLACE FUNCTION subscription_current(p_user UUID, p_now TIMESTAMPTZ, p_sandbox BOOLEAN)
RETURNS JSONB LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT jsonb_build_object(
    'active', live, 'productId', product_id, 'inTrial', in_trial,
    'expiresAt', to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'willRenew', will_renew, 'environment', environment)
  FROM (
    SELECT *, revoked_at IS NULL AND GREATEST(expires_at, grace_until) > p_now AS live
    FROM app_store_subscriptions
    WHERE user_id = p_user AND (p_sandbox OR environment = 'production')
  ) s
  ORDER BY live DESC, expires_at DESC
  LIMIT 1
$$;

REVOKE ALL ON FUNCTION subscription_apply(UUID, TEXT, TEXT, TEXT, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION subscription_current(UUID, TIMESTAMPTZ, BOOLEAN) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION subscription_apply(UUID, TEXT, TEXT, TEXT, BOOLEAN, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, TIMESTAMPTZ, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION subscription_current(UUID, TIMESTAMPTZ, BOOLEAN) TO service_role;
