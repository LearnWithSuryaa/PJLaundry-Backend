# PJLaundry Backend

REST API Express/TypeScript untuk aplikasi mobile PJLaundry dengan Supabase
sebagai database dan autentikasi.

## Menjalankan lokal

1. Salin `.env.example` menjadi `.env`.
2. Isi `SUPABASE_URL` dan `SUPABASE_ANON_KEY`.
3. Install dependency: `npm install`.
4. Jalankan development server: `npm run dev`.

API tersedia di `http://localhost:3000/api/v1`. Health check:
`GET /api/v1/health`.

## Verifikasi

```bash
npm run typecheck
npm run build
npm test
```

## Deployment Render

- Root directory: repository root.
- Build command: `npm install && npm run build`.
- Start command: `npm start`.
- Set `PORT`, `NODE_ENV`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, dan
  `CORS_ORIGINS` pada environment Render.

Migration Supabase berada di `supabase/migrations`. Jalankan migration dan
seed melalui Supabase CLI atau SQL Editor sebelum menguji endpoint data.
Untuk fitur admin, terapkan seluruh migration admin terbaru sesuai urutan
timestamp, termasuk migration hardening RPC.

## Deployment Vercel

Project ini menyediakan entrypoint serverless di `api/index.ts`. Hubungkan
repository GitHub ke Vercel dengan root directory repository ini dan gunakan
build command `npm run build`. Vercel akan mendeteksi fungsi Node pada folder
`api/`; start command tidak diperlukan.

Set environment variables berikut di Vercel:

```text
NODE_ENV=production
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_ANON_KEY=your-supabase-anon-key
CORS_ORIGINS=https://admin.example.com
```

Jika dashboard lokal perlu mengakses API production, tambahkan origin lokal
ke daftar tersebut, dipisahkan koma:

```text
CORS_ORIGINS=https://admin.example.com,http://localhost:5173
```

Simpan perubahan pada Vercel Environment Variables untuk environment yang
digunakan dan deploy ulang. Hanya tambahkan origin yang memang dipercaya.

Set `engines.node` ke `24.x` agar versi runtime sesuai dengan versi Node yang
didukung Vercel. Wildcard CORS akan ditolak saat `NODE_ENV=production`.

Setelah deploy, endpoint tersedia pada
`https://<project>.vercel.app/api/v1/health`. Jangan upload `.env` atau
`SUPABASE_SERVICE_ROLE_KEY`.
