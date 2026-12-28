-- Payment attempts are recorded separately from laundry progress.
CREATE TABLE IF NOT EXISTS public.payment_records (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  method TEXT NOT NULL CHECK (method IN ('cash_pickup', 'qris_pickup', 'gateway')),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'paid', 'failed', 'expired', 'refunded')),
  amount DECIMAL(12,2) NOT NULL CHECK (amount >= 0),
  provider_reference TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  paid_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS payment_records_order_idx
  ON public.payment_records(order_id, created_at DESC);
