-- Persist status notifications so a scheduled worker can deliver and retry them.
CREATE TABLE IF NOT EXISTS public.order_push_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  user_id UUID NOT NULL,
  order_number TEXT NOT NULL,
  status TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  available_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  lease_until TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS order_push_outbox_pending_idx
  ON public.order_push_outbox(available_at) WHERE completed_at IS NULL;

CREATE OR REPLACE FUNCTION public.enqueue_order_status_push()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.order_push_outbox(order_id, user_id, order_number, status)
      VALUES (NEW.id, NEW.user_id, NEW.order_number, NEW.status);
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS order_status_push_enqueue ON public.orders;
CREATE TRIGGER order_status_push_enqueue AFTER UPDATE OF status ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.enqueue_order_status_push();

CREATE OR REPLACE FUNCTION public.claim_order_pushes()
RETURNS SETOF public.order_push_outbox
LANGUAGE sql SET search_path = public AS $$
  WITH candidates AS (
    SELECT id FROM public.order_push_outbox
      WHERE completed_at IS NULL AND attempts < 8 AND available_at <= now()
        AND (lease_until IS NULL OR lease_until < now())
      ORDER BY created_at LIMIT 50 FOR UPDATE SKIP LOCKED
  )
  UPDATE public.order_push_outbox q
    SET lease_until = now() + interval '5 minutes', attempts = q.attempts + 1
    FROM candidates c WHERE q.id = c.id RETURNING q.*;
$$;

-- Record customer cancellation in the same transaction as the status change.
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS customer_cancelled_at TIMESTAMPTZ;
CREATE OR REPLACE FUNCTION public.record_customer_cancellation()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled'
     AND NEW.customer_cancelled_at IS NOT NULL THEN
    INSERT INTO public.order_status_history(order_id, from_status, to_status, changed_by, reason)
      VALUES (NEW.id, OLD.status, NEW.status, NEW.user_id, 'Dibatalkan pelanggan');
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS record_customer_cancel ON public.orders;
CREATE TRIGGER record_customer_cancel AFTER UPDATE OF status ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.record_customer_cancellation();
