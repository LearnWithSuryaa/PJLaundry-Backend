# Rilis checkout

## Aturan yang diterapkan

- Harga dihitung ulang oleh backend. Biaya express tambahan Rp 5.000 per unit untuk layanan non express.
- Pewangi reguler gratis, lavender Rp 3.000, sensitive Rp 5.000, dan extra Rp 4.000 per pesanan.
- Ongkir Rp 5.000, gratis jika subtotal termasuk express mencapai Rp 30.000.
- Promo diperiksa menurut periode aktif dan minimum subtotal termasuk express. Aturan pelanggan pertama, kategori, dan express diatur melalui field promo.
- Pembayaran dicatat saat penjemputan melalui tunai atau QRIS. Endpoint admin untuk mencatat pembayaran adalah PATCH /api/v1/admin/orders/:id/payment dengan payment_method cash_pickup atau qris_pickup. Integrasi pembayaran digital otomatis belum tersedia.
- Pelanggan dapat membatalkan pesanan pending atau confirmed yang belum dibayar. Pesanan lain memerlukan bantuan petugas.
- Jadwal memakai Asia/Jakarta dan batas slot pukul 10, 14, 17. Kapasitas awal 10 pesanan per outlet per slot dapat diubah melalui pengelolaan outlet.
- Pengulangan checkout memakai request_key yang sama. Mobile menyimpan permintaan terakhir sampai respons berhasil diterima.

## Urutan rilis

1. Siapkan proyek Supabase staging dan cadangan database sebelum migration.
2. Terapkan migration menurut urutan timestamp, termasuk migration checkout, antrean push, dan kelayakan promo terbaru.
3. Deploy backend staging dengan Node 24 dan konfigurasi Supabase yang sudah digunakan proyek.
4. Bangun mobile dengan EXPO_PUBLIC_API_URL mengarah ke staging. Backend checkout baru memerlukan request_key, expected_total, tanggal ISO, dan outlet. Mobile lama perlu diperbarui bersama backend.
5. Jalankan worker terjadwal dari hasil build dengan npm run push:worker. Gunakan lingkungan worker yang menyediakan koneksi database admin yang sudah dikonfigurasi. Jadwalkan tiap menit dan pantau order_push_outbox yang mencapai delapan percobaan.
6. Periksa alur pemesanan, perubahan harga, slot penuh, pengulangan permintaan, pencatatan pembayaran, dan perubahan status pada staging.
7. Rilis terbatas setelah alur staging disetujui.

## Operasional

GET /api/v1/health menunjukkan proses hidup. GET /api/v1/ready memeriksa koneksi database dan mengembalikan 503 jika tidak tersedia.

Pengiriman push berjalan setidaknya sekali. Pengiriman ulang setelah kegagalan sebagian dapat menghasilkan notifikasi ganda. Pantau antrean yang belum selesai dan catatan last_error.

Jika rilis bermasalah, hentikan perluasan rilis dan pulihkan versi aplikasi yang kompatibel dengan skema yang terpasang. Perubahan skema bersifat tambahan. Pemulihan database harus mengikuti cadangan yang tersedia dan memperhitungkan pesanan yang sudah masuk.

## Pengiriman langsung

Perubahan status melalui admin mencoba mengirim notifikasi setelah status tersimpan. Antrean menyimpan pekerjaan dan worker dapat mencoba ulang jika pengiriman gagal. Worker tetap perlu dijalankan berkala untuk pekerjaan yang tertunda. Pengiriman dapat terulang jika layanan menerima pesan tetapi pencatatan hasil gagal.
