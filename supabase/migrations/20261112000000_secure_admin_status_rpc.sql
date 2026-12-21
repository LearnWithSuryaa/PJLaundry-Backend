-- Harden authorization in the SECURITY DEFINER RPC. The previous comparison
-- evaluated to NULL when the JWT had no app role, and PL/pgSQL IF treats NULL
-- as not true. IS DISTINCT FROM rejects both missing and non-admin roles.
CREATE OR REPLACE FUNCTION public.admin_change_order_status(
  p_order_id UUID,
  p_to_status VARCHAR(30),
  p_reason TEXT DEFAULT NULL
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
  IF auth.uid() IS NULL
    OR (auth.jwt() -> 'app_metadata' ->> 'pjlaundry_role') IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'Admin role required';
  END IF;

  SELECT * INTO current_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;

  old_status := current_order.status;
  allowed := CASE old_status
    WHEN 'pending' THEN p_to_status IN ('confirmed', 'cancelled')
    WHEN 'confirmed' THEN p_to_status IN ('pickup_scheduled', 'cancelled')
    WHEN 'pickup_scheduled' THEN p_to_status IN ('processing', 'cancelled')
    WHEN 'processing' THEN p_to_status = 'completed'
    ELSE FALSE
  END;
  IF allowed IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'Invalid status transition'; END IF;
  IF p_to_status = 'cancelled' AND NULLIF(BTRIM(p_reason), '') IS NULL THEN
    RAISE EXCEPTION 'Cancellation reason required';
  END IF;

  UPDATE public.orders
  SET status = p_to_status
  WHERE id = p_order_id
  RETURNING * INTO current_order;

  INSERT INTO public.order_status_history(order_id, from_status, to_status, changed_by, reason)
  VALUES (p_order_id, old_status, p_to_status, auth.uid(), NULLIF(BTRIM(p_reason), ''));
  RETURN current_order;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_change_order_status(UUID, VARCHAR(30), TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_change_order_status(UUID, VARCHAR(30), TEXT) TO authenticated;
