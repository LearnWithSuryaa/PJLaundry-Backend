# PJLaundry business roles

The backend recognizes these business roles:

- `customer` (default when no valid role is assigned)
- `cashier`
- `admin`

The role is read from the verified Supabase user's
`app_metadata.pjlaundry_role`. It must be assigned by a trusted server using
the Supabase Admin API. Do not put it in `user_metadata`: users can edit that
field themselves. Do not expose the service-role key in the web or mobile app.

All `/api/v1/admin/*` endpoints require a valid access token and `admin` role.
The initial endpoints support service, promo, and outlet create/read/update;
all-order listing and constrained status changes; and review visibility
moderation. There are no delete endpoints. Catalog rows should be deactivated
to preserve historical references. Review text is not editable through admin
routes. Order status changes are audited and cancellation requires a reason.

Status transitions currently allowed are `pending -> confirmed`,
`confirmed -> pickup_scheduled`, `pickup_scheduled -> processing`, and
`processing -> completed`; cancellation is allowed before processing begins.
The order status RPC and audit insert run in one database transaction.

The middleware is ready to support `cashier`, but no cashier permissions have
been defined yet. Apply migrations in timestamp order, including
`20261111000000_admin_data_management.sql` and
`20261112000000_secure_admin_status_rpc.sql`, before using admin endpoints.

For an initial admin assignment, a trusted one-off server-side operation can
call `supabase.auth.admin.updateUserById(userId, { app_metadata: {
pjlaundry_role: "admin" } })`. This operation requires the service-role key and
must only run in a trusted environment. Have the user sign out and sign in
again after assignment so their access token contains fresh role claims.

