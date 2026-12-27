-- Checkout details and retryable order creation.
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS request_key TEXT,
  ADD COLUMN IF NOT EXISTS request_data JSONB,
  ADD COLUMN IF NOT EXISTS price_breakdown JSONB,
  ADD COLUMN IF NOT EXISTS payment_method TEXT,
  ADD COLUMN IF NOT EXISTS payment_status TEXT NOT NULL DEFAULT 'unknown',
  ADD COLUMN IF NOT EXISTS payment_paid_at TIMESTAMPTZ;

ALTER TABLE public.orders ALTER COLUMN payment_status SET DEFAULT 'unpaid';

ALTER TABLE public.outlets ADD COLUMN IF NOT EXISTS pickup_slot_capacity INTEGER NOT NULL DEFAULT 10 CHECK (pickup_slot_capacity > 0);

CREATE UNIQUE INDEX IF NOT EXISTS orders_user_request_key_unique
  ON public.orders(user_id, request_key) WHERE request_key IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.pickup_slot_reservations (
  outlet_id UUID NOT NULL REFERENCES public.outlets(id) ON DELETE CASCADE,
  pickup_date VARCHAR(50) NOT NULL,
  pickup_slot VARCHAR(50) NOT NULL,
  reserved_count INTEGER NOT NULL DEFAULT 0 CHECK (reserved_count >= 0),
  PRIMARY KEY (outlet_id, pickup_date, pickup_slot)
);

INSERT INTO public.pickup_slot_reservations(outlet_id, pickup_date, pickup_slot, reserved_count)
  SELECT outlet_id, pickup_date, pickup_slot, count(*)::integer FROM public.orders
  WHERE outlet_id IS NOT NULL AND pickup_date ~ '^\d{4}-\d{2}-\d{2}$' AND status <> 'cancelled'
  GROUP BY outlet_id, pickup_date, pickup_slot
  ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.release_cancelled_pickup_slot()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' AND NEW.outlet_id IS NOT NULL THEN
    UPDATE public.pickup_slot_reservations SET reserved_count = greatest(0, reserved_count - 1)
      WHERE outlet_id = NEW.outlet_id AND pickup_date = NEW.pickup_date AND pickup_slot = NEW.pickup_slot;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS release_pickup_on_cancel ON public.orders;
CREATE TRIGGER release_pickup_on_cancel AFTER UPDATE OF status ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.release_cancelled_pickup_slot();

CREATE OR REPLACE FUNCTION public.create_checkout_order(
  p_request_key TEXT, p_request_data JSONB, p_order_number VARCHAR,
  p_outlet_id UUID, p_total_price DECIMAL, p_pickup_address TEXT,
  p_pickup_date VARCHAR, p_pickup_slot VARCHAR, p_order_notes TEXT,
  p_items JSONB, p_breakdown JSONB, p_payment_method TEXT
) RETURNS public.orders
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  existing_order public.orders;
  created_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':' || p_request_key, 0));
  SELECT * INTO existing_order FROM public.orders
    WHERE user_id = auth.uid() AND request_key = p_request_key;
  IF FOUND THEN
    IF existing_order.request_data IS DISTINCT FROM p_request_data THEN
      RAISE EXCEPTION 'Request key already used for a different order';
    END IF;
    RETURN existing_order;
  END IF;
  -- Serialize reservations for this outlet and slot.
  PERFORM pg_advisory_xact_lock(hashtextextended(
    p_outlet_id::text || ':' || p_pickup_date || ':' || p_pickup_slot, 0));
  IF NOT EXISTS (SELECT 1 FROM public.outlets WHERE id = p_outlet_id AND is_active) THEN
    RAISE EXCEPTION 'Outlet tidak tersedia';
  END IF;
  INSERT INTO public.pickup_slot_reservations(outlet_id, pickup_date, pickup_slot, reserved_count)
    VALUES (p_outlet_id, p_pickup_date, p_pickup_slot, 0) ON CONFLICT DO NOTHING;
  UPDATE public.pickup_slot_reservations SET reserved_count = reserved_count + 1
    WHERE outlet_id = p_outlet_id AND pickup_date = p_pickup_date AND pickup_slot = p_pickup_slot
      AND reserved_count < (SELECT pickup_slot_capacity FROM public.outlets WHERE id = p_outlet_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'Slot penjemputan penuh. Pilih slot lain.'; END IF;
  INSERT INTO public.orders (
    order_number, user_id, outlet_id, status, total_price, pickup_address,
    pickup_date, pickup_slot, order_notes, request_key, request_data,
    price_breakdown, payment_method, payment_status
  ) VALUES (
    p_order_number, auth.uid(), p_outlet_id, 'confirmed', p_total_price,
    p_pickup_address, p_pickup_date, p_pickup_slot, p_order_notes,
    p_request_key, p_request_data, p_breakdown, p_payment_method, 'unpaid'
  ) RETURNING * INTO created_order;
  INSERT INTO public.order_items(order_id, service_id, quantity, unit_price, subtotal, notes)
    SELECT created_order.id, item.service_id, item.quantity, item.unit_price, item.subtotal, item.notes
    FROM jsonb_to_recordset(p_items) AS item(
      service_id VARCHAR(50), quantity DECIMAL(10,2), unit_price DECIMAL(12,2),
      subtotal DECIMAL(12,2), notes TEXT
    );
  RETURN created_order;
END;
$$;

ALTER TABLE public.reviews ADD COLUMN IF NOT EXISTS service_name TEXT;
