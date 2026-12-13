-- PostgreSQL persistence model for a server-backed TB PAY deployment.
-- Store credential hashes and secrets in a managed secret store, never in browser rows.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE merchants (
  id text PRIMARY KEY,
  name text NOT NULL,
  status text NOT NULL DEFAULT 'Active' CHECK (status IN ('Active', 'Suspended')),
  payin_fee numeric(12, 2) NOT NULL DEFAULT 0 CHECK (payin_fee >= 0),
  payout_fee numeric(12, 2) NOT NULL DEFAULT 0 CHECK (payout_fee >= 0),
  extra_payout_fee numeric(12, 2) NOT NULL DEFAULT 0 CHECK (extra_payout_fee >= 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE app_users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  merchant_id text REFERENCES merchants(id),
  role text NOT NULL CHECK (role IN ('Merchant', 'Admin')),
  login_id text NOT NULL UNIQUE,
  password_hash text NOT NULL,
  totp_secret_ciphertext text,
  two_factor_enabled boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((role = 'Merchant' AND merchant_id IS NOT NULL) OR (role = 'Admin' AND merchant_id IS NULL))
);

CREATE TABLE merchant_upstream_keys (
  merchant_id text NOT NULL REFERENCES merchants(id),
  key_type text NOT NULL CHECK (key_type IN ('payin', 'payout')),
  secret_reference text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (merchant_id, key_type)
);

CREATE TABLE wallets (
  merchant_id text PRIMARY KEY REFERENCES merchants(id),
  available_balance numeric(18, 2) NOT NULL DEFAULT 0,
  in_process_balance numeric(18, 2) NOT NULL DEFAULT 0,
  total_payin numeric(18, 2) NOT NULL DEFAULT 0,
  total_payout numeric(18, 2) NOT NULL DEFAULT 0,
  total_fees numeric(18, 2) NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE payin_orders (
  order_no text PRIMARY KEY,
  merchant_id text NOT NULL REFERENCES merchants(id),
  amount numeric(18, 2) NOT NULL CHECK (amount > 0),
  fee numeric(18, 2) NOT NULL CHECK (fee >= 0),
  net_amount numeric(18, 2) NOT NULL,
  qr_nonce text NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  utr text CHECK (utr IS NULL OR utr ~ '^[0-9]{12}$'),
  status text NOT NULL CHECK (status IN ('Pending', 'Success', 'Expired', 'Rejected')),
  created_at timestamptz NOT NULL DEFAULT now(),
  approved_at timestamptz
);

CREATE INDEX payin_orders_merchant_created_idx ON payin_orders (merchant_id, created_at DESC);
CREATE INDEX payin_orders_status_idx ON payin_orders (status, created_at);

CREATE TABLE payout_orders (
  order_no text PRIMARY KEY,
  merchant_id text NOT NULL REFERENCES merchants(id),
  rail text NOT NULL CHECK (rail IN ('BANK', 'USDT_TRC20')),
  beneficiary_name text NOT NULL,
  bank_name text,
  account_number text,
  ifsc text,
  usdt_address text,
  amount numeric(18, 2) NOT NULL CHECK (amount > 0),
  fee numeric(18, 2) NOT NULL CHECK (fee >= 0),
  utr text,
  status text NOT NULL CHECK (status IN ('Pending', 'Success', 'Rejected')),
  created_at timestamptz NOT NULL DEFAULT now(),
  approved_at timestamptz,
  CHECK (
    (rail = 'BANK' AND account_number IS NOT NULL AND ifsc IS NOT NULL)
    OR (rail = 'USDT_TRC20' AND usdt_address IS NOT NULL)
  )
);

CREATE INDEX payout_orders_merchant_created_idx ON payout_orders (merchant_id, created_at DESC);
CREATE INDEX payout_orders_status_idx ON payout_orders (status, created_at);

CREATE TABLE saved_beneficiaries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  merchant_id text NOT NULL REFERENCES merchants(id),
  rail text NOT NULL CHECK (rail IN ('BANK', 'USDT_TRC20')),
  beneficiary_name text NOT NULL,
  bank_name text,
  account_number text,
  ifsc text,
  usdt_address text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (rail = 'BANK' AND account_number IS NOT NULL AND ifsc IS NOT NULL)
    OR (rail = 'USDT_TRC20' AND usdt_address IS NOT NULL)
  )
);

CREATE TABLE ledger_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  merchant_id text NOT NULL REFERENCES merchants(id),
  reference text NOT NULL,
  kind text NOT NULL,
  amount numeric(18, 2) NOT NULL CHECK (amount >= 0),
  fee numeric(18, 2) NOT NULL DEFAULT 0 CHECK (fee >= 0),
  before_balance numeric(18, 2) NOT NULL,
  after_balance numeric(18, 2) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (merchant_id, reference, kind)
);

CREATE TABLE ledger_entries (
  id bigserial PRIMARY KEY,
  transaction_id uuid NOT NULL REFERENCES ledger_transactions(id),
  account_code text NOT NULL,
  side text NOT NULL CHECK (side IN ('debit', 'credit')),
  amount numeric(18, 2) NOT NULL CHECK (amount > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX ledger_transactions_merchant_created_idx ON ledger_transactions (merchant_id, created_at DESC);
CREATE INDEX ledger_entries_transaction_idx ON ledger_entries (transaction_id);

CREATE TABLE activity_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  merchant_id text REFERENCES merchants(id),
  actor_type text NOT NULL CHECK (actor_type IN ('Merchant', 'Admin', 'System')),
  actor_id text NOT NULL,
  action text NOT NULL,
  before_balance numeric(18, 2) NOT NULL DEFAULT 0,
  after_balance numeric(18, 2) NOT NULL DEFAULT 0,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX activity_log_merchant_created_idx ON activity_log (merchant_id, created_at DESC);
CREATE INDEX activity_log_action_created_idx ON activity_log (action, created_at DESC);

CREATE FUNCTION prevent_append_only_mutation() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'activity_log is append-only';
END;
$$;

CREATE TRIGGER activity_log_append_only
BEFORE UPDATE OR DELETE ON activity_log
FOR EACH ROW EXECUTE FUNCTION prevent_append_only_mutation();

CREATE TRIGGER ledger_transactions_append_only
BEFORE UPDATE OR DELETE ON ledger_transactions
FOR EACH ROW EXECUTE FUNCTION prevent_append_only_mutation();

CREATE TRIGGER ledger_entries_append_only
BEFORE UPDATE OR DELETE ON ledger_entries
FOR EACH ROW EXECUTE FUNCTION prevent_append_only_mutation();

CREATE FUNCTION ensure_balanced_ledger_transaction() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  debit_total numeric(18, 2);
  credit_total numeric(18, 2);
BEGIN
  SELECT
    COALESCE(sum(amount) FILTER (WHERE side = 'debit'), 0),
    COALESCE(sum(amount) FILTER (WHERE side = 'credit'), 0)
  INTO debit_total, credit_total
  FROM ledger_entries
  WHERE transaction_id = NEW.transaction_id;

  IF debit_total <= 0 OR debit_total <> credit_total THEN
    RAISE EXCEPTION 'ledger transaction % is not balanced', NEW.transaction_id;
  END IF;
  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER ledger_entries_must_balance
AFTER INSERT ON ledger_entries
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION ensure_balanced_ledger_transaction();
