# Alur pembayaran PJLaundry

## Pembayaran pelanggan

Pesanan menyimpan total yang dihitung backend. Pelanggan dapat membayar tunai saat penjemputan, QRIS saat penjemputan, atau melalui gateway ketika metode tersebut tersedia.

Status pembayaran dan status pengerjaan laundry dicatat secara terpisah.

| Status | Arti |
| --- | --- |
| unpaid | Pembayaran belum dilakukan |
| pending | Pembayaran melalui gateway sedang menunggu hasil |
| paid | Pembayaran sudah dicatat sebagai diterima |
| failed | Percobaan pembayaran gagal |
| expired | Batas pembayaran berakhir |
| refunded | Dana telah dikembalikan |

## Operasional

1. Pelanggan membuat pesanan dengan total dari backend.
2. Untuk gateway, proses pembayaran dimulai setelah pesanan tercatat.
3. Pelanggan menyelesaikan pembayaran dan status pembayaran diperbarui setelah hasil pembayaran diketahui.
4. Admin melihat status pembayaran bersama status pesanan.
5. Kurir mencatat penjemputan dan pengantaran sesuai penugasan.
6. Untuk tunai dan QRIS saat penjemputan, petugas mencatat penerimaan pembayaran sesuai prosedur outlet.

## Integrasi berikutnya

Modul payments/payment.lifecycle.ts mendefinisikan status dan perpindahan status pembayaran. Integrasi gateway perlu menghubungkan referensi pembayaran dengan pesanan dan menyimpan riwayat setiap percobaan. Pembayaran yang gagal atau kedaluwarsa dapat dicoba kembali selama pesanan masih berlaku.

Pembatalan ketika pembayaran masih pending atau sudah paid memerlukan penyelesaian status pembayaran terlebih dahulu. Pengembalian dana dicatat setelah proses pengembalian selesai.

## Kontrak modul

Tabel payment_records menyimpan satu baris per percobaan pembayaran. Modul payment.records.ts menyediakan fungsi pencatatan percobaan, perubahan status, dan pembacaan riwayat. Admin dapat membaca riwayat melalui GET /api/v1/admin/orders/:id/payments.

Penerapan migration diperlukan sebelum riwayat dapat digunakan. Integrasi penyedia perlu memanggil fungsi pencatatan dengan nominal dari pesanan dan menyelaraskan status ringkas pada orders setelah hasil pembayaran tercatat. Alur pembayaran tunai yang sudah ada tetap memakai pencatatan admin.
