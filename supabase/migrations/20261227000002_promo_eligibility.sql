-- Eligibility rules for checkout promotions.
ALTER TABLE public.promos
  ADD COLUMN IF NOT EXISTS first_order_only BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS express_only BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS eligible_categories TEXT[]
    CHECK (eligible_categories IS NULL OR (
      cardinality(eligible_categories) > 0 AND
      eligible_categories <@ ARRAY['kiloan', 'satuan', 'special']::text[]
    ));

-- Match the rules described by the existing seeded promotions.
UPDATE public.promos SET first_order_only = true, eligible_categories = ARRAY['kiloan','satuan']
  WHERE code = 'PJNEW20';
UPDATE public.promos SET express_only = true WHERE code = 'KILATHEMAT';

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
  -- Serialize all checkouts for a customer so first-order eligibility remains consistent.
  PERFORM pg_advisory_xact_lock(hashtextextended('checkout-user:' || auth.uid()::text, 0));
  IF NULLIF(BTRIM(p_request_data->>'promo_code'), '') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.promos
      WHERE code = UPPER(BTRIM(p_request_data->>'promo_code')) AND first_order_only)
      AND EXISTS (SELECT 1 FROM public.orders WHERE user_id = auth.uid() AND status <> 'cancelled') THEN
      RAISE EXCEPTION 'Promo ini hanya berlaku untuk pesanan pertama.';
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
  RETURN created_order;
END;
$$;
