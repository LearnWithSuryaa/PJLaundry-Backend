-- Admins can manage catalogs but cannot delete records. Deactivate records
-- that have entered operational use so old orders retain their references.
CREATE POLICY "Admins read all services" ON public.services FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins insert services" ON public.services FOR INSERT TO authenticated
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins update services" ON public.services FOR UPDATE TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin')
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

CREATE POLICY "Admins read all promos" ON public.promos FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins insert promos" ON public.promos FOR INSERT TO authenticated
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins update promos" ON public.promos FOR UPDATE TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin')
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

CREATE POLICY "Admins read all outlets" ON public.outlets FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins insert outlets" ON public.outlets FOR INSERT TO authenticated
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins update outlets" ON public.outlets FOR UPDATE TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin')
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

CREATE POLICY "Admins read all orders" ON public.orders FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins read all order items" ON public.order_items FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins read all reviews" ON public.reviews FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
CREATE POLICY "Admins moderate reviews" ON public.reviews FOR UPDATE TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin')
  WITH CHECK ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');
-- Keep review content and author fields immutable even for direct PostgREST calls.
REVOKE UPDATE ON public.reviews FROM authenticated;
GRANT UPDATE (is_published) ON public.reviews TO authenticated;
 
CREATE TABLE public.order_status_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  from_status VARCHAR(30) NOT NULL,
  to_status VARCHAR(30) NOT NULL,
  changed_by UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  reason TEXT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX idx_order_status_history_order ON public.order_status_history(order_id, created_at DESC);
ALTER TABLE public.order_status_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Admins read order status history" ON public.order_status_history FOR SELECT TO authenticated
  USING ((auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') = 'admin');

CREATE OR REPLACE FUNCTION public.admin_change_order_status(
  p_order_id UUID, p_to_status VARCHAR(30), p_reason TEXT DEFAULT NULL
)
RETURNS public.orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  current_order public.orders;
  old_status VARCHAR(30);
  allowed BOOLEAN := FALSE;
BEGIN
  IF auth.uid() IS NULL OR (auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') <> 'admin' THEN
    RAISE EXCEPTION 'Admin role required';
  END IF;
  SELECT * INTO current_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;
  old_status := current_order.status;
  allowed := CASE old_status
    WHEN 'pending' THEN p_to_status IN ('confirmed', 'cancelled')
    WHEN 'confirmed' THEN p_to_status IN ('pickup_scheduled', 'cancelled')
    WHEN 'pickup_scheduled' THEN p_to_status IN ('processing', 'cancelled')
    WHEN 'processing' THEN p_to_status = 'completed'
    ELSE FALSE
  END;
  IF NOT allowed THEN RAISE EXCEPTION 'Invalid status transition'; END IF;
  IF p_to_status = 'cancelled' AND NULLIF(BTRIM(p_reason), '') IS NULL THEN
    RAISE EXCEPTION 'Cancellation reason required';
  END IF;
  UPDATE public.orders SET status = p_to_status WHERE id = p_order_id RETURNING * INTO current_order;
  INSERT INTO public.order_status_history(order_id, from_status, to_status, changed_by, reason)
  VALUES (p_order_id, old_status, p_to_status, auth.uid(), NULLIF(BTRIM(p_reason), ''));
  RETURN current_order;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_change_order_status(UUID, VARCHAR(30), TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_change_order_status(UUID, VARCHAR(30), TEXT) TO authenticated;
