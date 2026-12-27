-- Promo usage is reserved with the order and released on cancellation.
ALTER TABLE public.promos
  ADD COLUMN IF NOT EXISTS max_uses INTEGER CHECK (max_uses IS NULL OR max_uses > 0),
  ADD COLUMN IF NOT EXISTS max_uses_per_user INTEGER CHECK (max_uses_per_user IS NULL OR max_uses_per_user > 0);

CREATE TABLE IF NOT EXISTS public.promo_redemptions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  promo_id UUID NOT NULL REFERENCES public.promos(id) ON DELETE RESTRICT,
  order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE CASCADE,
  user_id UUID NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  released_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS promo_redemptions_active_idx
  ON public.promo_redemptions(promo_id, user_id) WHERE released_at IS NULL;

-- Include orders created with the previous checkout implementation.
INSERT INTO public.promo_redemptions(promo_id, order_id, user_id, created_at, released_at)
  SELECT p.id, o.id, o.user_id, o.created_at,
    CASE WHEN o.status = 'cancelled' THEN o.updated_at ELSE NULL END
  FROM public.orders o JOIN public.promos p
    ON p.code = UPPER(BTRIM(o.request_data->>'promo_code'))
  WHERE NULLIF(BTRIM(o.request_data->>'promo_code'), '') IS NOT NULL
  ON CONFLICT (order_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.release_promo_on_cancel()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
    UPDATE public.promo_redemptions SET released_at = now()
      WHERE order_id = NEW.id AND released_at IS NULL;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS release_promo_on_cancel ON public.orders;
CREATE TRIGGER release_promo_on_cancel AFTER UPDATE OF status ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.release_promo_on_cancel();

CREATE OR REPLACE FUNCTION public.promo_usage_totals()
RETURNS TABLE(promo_id UUID, used BIGINT)
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT promo_id, count(*) FROM public.promo_redemptions
    WHERE released_at IS NULL GROUP BY promo_id;
$$;

CREATE TABLE IF NOT EXISTS public.closed_checkout_requests (
  user_id UUID NOT NULL,
  request_key TEXT NOT NULL,
  closed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, request_key)
);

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
  selected_promo public.promos;
  promo_used BIGINT;
  customer_used BIGINT;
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
  IF EXISTS (SELECT 1 FROM public.closed_checkout_requests
    WHERE user_id = auth.uid() AND request_key = p_request_key) THEN
    RAISE EXCEPTION 'Permintaan checkout sudah ditutup.';
  END IF;
  -- Serialize all checkouts for a customer so first-order eligibility remains consistent.
  PERFORM pg_advisory_xact_lock(hashtextextended('checkout-user:' || auth.uid()::text, 0));
  IF NULLIF(BTRIM(p_request_data->>'promo_code'), '') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.promos
      WHERE code = UPPER(BTRIM(p_request_data->>'promo_code')) AND first_order_only)
      AND EXISTS (SELECT 1 FROM public.orders WHERE user_id = auth.uid() AND status <> 'cancelled') THEN
      RAISE EXCEPTION 'Promo ini hanya berlaku untuk pesanan pertama.';
    END IF;
  END IF;
  IF NULLIF(BTRIM(p_request_data->>'promo_code'), '') IS NOT NULL THEN
    SELECT * INTO selected_promo FROM public.promos
      WHERE code = UPPER(BTRIM(p_request_data->>'promo_code'))
        AND is_active AND start_date <= now() AND end_date >= now();
    IF NOT FOUND THEN RAISE EXCEPTION 'Promo tidak tersedia.'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('promo-quota:' || selected_promo.id::text, 0));
    -- Read the current limits after acquiring the lock.
    SELECT * INTO selected_promo FROM public.promos WHERE id = selected_promo.id
      AND is_active AND start_date <= now() AND end_date >= now();
    IF NOT FOUND THEN RAISE EXCEPTION 'Promo tidak tersedia.'; END IF;
    IF selected_promo.first_order_only AND EXISTS (
      SELECT 1 FROM public.orders WHERE user_id = auth.uid() AND status <> 'cancelled'
    ) THEN RAISE EXCEPTION 'Promo ini hanya berlaku untuk pesanan pertama.'; END IF;
    SELECT count(*), count(*) FILTER (WHERE user_id = auth.uid())
      INTO promo_used, customer_used FROM public.promo_redemptions
      WHERE promo_id = selected_promo.id AND released_at IS NULL;
    IF selected_promo.max_uses IS NOT NULL AND promo_used >= selected_promo.max_uses THEN
      RAISE EXCEPTION 'Kuota promo sudah habis.';
    END IF;
    IF selected_promo.max_uses_per_user IS NOT NULL AND customer_used >= selected_promo.max_uses_per_user THEN
      RAISE EXCEPTION 'Kuota promo untuk pelanggan ini sudah habis.';
    END IF;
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
  IF selected_promo.id IS NOT NULL THEN
    INSERT INTO public.promo_redemptions(promo_id, order_id, user_id)
      VALUES (selected_promo.id, created_order.id, auth.uid());
  END IF;
  RETURN created_order;
END;
$$;

-- Resolve an uncertain checkout before allowing a different request key.
CREATE OR REPLACE FUNCTION public.resolve_checkout_request(p_request_key TEXT)
RETURNS public.orders
LANGUAGE plpgsql SET search_path = public AS $$
DECLARE
  existing_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication is required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':' || p_request_key, 0));
  SELECT * INTO existing_order FROM public.orders
    WHERE user_id = auth.uid() AND request_key = p_request_key;
  IF FOUND THEN RETURN existing_order; END IF;
  INSERT INTO public.closed_checkout_requests(user_id, request_key)
    VALUES (auth.uid(), p_request_key) ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
