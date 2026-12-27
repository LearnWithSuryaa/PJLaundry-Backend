-- Harden checkout, slot reservation, promo redemption, push outbox, and customer cancellation under RLS.

ALTER TABLE public.pickup_slot_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promo_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.closed_checkout_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_push_outbox ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.promo_redemptions TO authenticated;
DROP POLICY IF EXISTS "Users read own promo redemptions" ON public.promo_redemptions;
CREATE POLICY "Users read own promo redemptions" ON public.promo_redemptions
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Admins read all promo redemptions" ON public.promo_redemptions;
CREATE POLICY "Admins read all promo redemptions" ON public.promo_redemptions
  FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

GRANT SELECT ON public.pickup_slot_reservations TO authenticated;
DROP POLICY IF EXISTS "Admins read pickup slot reservations" ON public.pickup_slot_reservations;
CREATE POLICY "Admins read pickup slot reservations" ON public.pickup_slot_reservations
  FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

GRANT SELECT, INSERT ON public.closed_checkout_requests TO authenticated;
DROP POLICY IF EXISTS "Users read own closed checkout requests" ON public.closed_checkout_requests;
CREATE POLICY "Users read own closed checkout requests" ON public.closed_checkout_requests
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users insert own closed checkout requests" ON public.closed_checkout_requests;
CREATE POLICY "Users insert own closed checkout requests" ON public.closed_checkout_requests
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

CREATE OR REPLACE FUNCTION public.release_cancelled_pickup_slot()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' AND NEW.outlet_id IS NOT NULL THEN
    UPDATE public.pickup_slot_reservations
      SET reserved_count = greatest(0, reserved_count - 1)
      WHERE outlet_id = NEW.outlet_id
        AND pickup_date = NEW.pickup_date
        AND pickup_slot = NEW.pickup_slot;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.release_promo_on_cancel()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
    UPDATE public.promo_redemptions
      SET released_at = now()
      WHERE order_id = NEW.id AND released_at IS NULL;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enqueue_order_status_push()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.order_push_outbox(order_id, user_id, order_number, status)
      VALUES (NEW.id, NEW.user_id, NEW.order_number, NEW.status);
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_customer_cancellation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
BEGIN
  IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled'
     AND NEW.customer_cancelled_at IS NOT NULL THEN
    INSERT INTO public.order_status_history(order_id, from_status, to_status, changed_by, reason)
      VALUES (NEW.id, OLD.status, NEW.status, NEW.user_id, 'Dibatalkan pelanggan');
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_order_pushes()
RETURNS SETOF public.order_push_outbox
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS $$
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
REVOKE ALL ON FUNCTION public.claim_order_pushes() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_order_pushes() TO service_role;

CREATE OR REPLACE FUNCTION public.promo_usage_totals()
RETURNS TABLE(promo_id UUID, used BIGINT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public AS $$
  SELECT promo_id, count(*) FROM public.promo_redemptions
    WHERE released_at IS NULL GROUP BY promo_id;
$$;
REVOKE ALL ON FUNCTION public.promo_usage_totals() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.promo_usage_totals() TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.create_checkout_order(
  p_request_key TEXT, p_request_data JSONB, p_order_number VARCHAR,
  p_outlet_id UUID, p_total_price DECIMAL, p_pickup_address TEXT,
  p_pickup_date VARCHAR, p_pickup_slot VARCHAR, p_order_notes TEXT,
  p_items JSONB, p_breakdown JSONB, p_payment_method TEXT
) RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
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

REVOKE ALL ON FUNCTION public.create_checkout_order(
  TEXT, JSONB, VARCHAR, UUID, DECIMAL, TEXT, VARCHAR, VARCHAR, TEXT, JSONB, JSONB, TEXT
) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_checkout_order(
  TEXT, JSONB, VARCHAR, UUID, DECIMAL, TEXT, VARCHAR, VARCHAR, TEXT, JSONB, JSONB, TEXT
) TO authenticated;

CREATE OR REPLACE FUNCTION public.resolve_checkout_request(p_request_key TEXT)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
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

REVOKE ALL ON FUNCTION public.resolve_checkout_request(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.resolve_checkout_request(TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.customer_cancel_order(p_order_id UUID)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  cancelled_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;

  UPDATE public.orders
    SET status = 'cancelled',
        customer_cancelled_at = now()
    WHERE id = p_order_id
      AND user_id = auth.uid()
      AND status IN ('pending', 'confirmed')
      AND payment_status = 'unpaid'
    RETURNING * INTO cancelled_order;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order cannot be cancelled';
  END IF;

  RETURN cancelled_order;
END;
$$;

REVOKE ALL ON FUNCTION public.customer_cancel_order(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.customer_cancel_order(UUID) TO authenticated;
