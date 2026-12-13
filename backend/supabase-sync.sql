CREATE TABLE IF NOT EXISTS public.tbpay_user_state (
  user_id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
  state jsonb NOT NULL CHECK (jsonb_typeof(state) = 'object'),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.touch_tbpay_user_state_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tbpay_user_state_updated_at ON public.tbpay_user_state;
CREATE TRIGGER tbpay_user_state_updated_at
  BEFORE UPDATE ON public.tbpay_user_state
  FOR EACH ROW
  EXECUTE FUNCTION public.touch_tbpay_user_state_updated_at();

ALTER TABLE public.tbpay_user_state ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.tbpay_user_state FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.tbpay_user_state TO authenticated;

DROP POLICY IF EXISTS "Users can read their own TB PAY state" ON public.tbpay_user_state;
CREATE POLICY "Users can read their own TB PAY state"
  ON public.tbpay_user_state FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can insert their own TB PAY state" ON public.tbpay_user_state;
CREATE POLICY "Users can insert their own TB PAY state"
  ON public.tbpay_user_state FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update their own TB PAY state" ON public.tbpay_user_state;
CREATE POLICY "Users can update their own TB PAY state"
  ON public.tbpay_user_state FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.tbpay_user_state;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END;
$$;
