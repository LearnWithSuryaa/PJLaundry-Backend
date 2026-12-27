# Aturan promo

Promo diperiksa saat estimasi dan dihitung ulang saat checkout.

## Pengaturan

Endpoint admin untuk membuat atau mengubah promo menerima field berikut.

- `first_order_only` membatasi promo pada pelanggan tanpa pesanan sebelumnya yang belum dibatalkan.
- `express_only` membatasi subtotal yang mendapat diskon ke layanan express atau layanan dengan tambahan express.
- `eligible_categories` berisi kategori yang diperbolehkan, yaitu `kiloan`, `satuan`, atau `special`. Nilai null berlaku untuk semua kategori.

Syarat kategori dan express diterapkan bersama. Minimum transaksi dan diskon dihitung dari subtotal layanan yang memenuhi syarat, termasuk biaya express. Ongkir dan pewangi tidak mendapat diskon. Batas maksimum mengikuti `max_discount` jika nilainya positif.

Migration kelayakan promo mengatur PJNEW20 untuk pesanan pertama kategori kiloan dan satuan. KILATHEMAT berlaku untuk layanan express. Nilai awal promo lain tetap tanpa pembatasan tambahan.

Pesanan yang dibatalkan tidak dihitung dalam syarat pesanan pertama. Checkout memeriksa kembali syarat tersebut saat menyimpan pesanan untuk menangani permintaan bersamaan.

## Tampilan mobile

Mobile menampilkan syarat promo terpilih, hasil estimasi dari backend, alasan penolakan, dan pilihan menghapus promo.

## Kuota dan pengulangan checkout

- `max_uses` membatasi penggunaan total. `max_uses_per_user` membatasi penggunaan per pelanggan. Nilai null berarti tanpa batas.
- API menampilkan `used_uses` dan `remaining_uses`. Sisa kuota dapat berubah sebelum konfirmasi.
- Penggunaan dicatat bersama penyimpanan order dalam transaksi database. Pembatalan mengembalikan kuota. Order selesai tetap menggunakan kuota.
- Mobile menyimpan permintaan sebelum mengirimnya dan menggunakan key yang sama saat mengulang. Jika hasil belum diketahui, pelanggan dapat mengulang atau memeriksa dan menutup permintaan. Penutupan mengembalikan order yang sudah tercatat atau mencegah permintaan lama membuat order setelah ditutup.
- Migration `20261227000003_promo_quota.sql` mencatat penggunaan dari order sebelumnya yang memiliki kode promo dalam request_data. Promo lama tanpa catatan tersebut memerlukan rekonsiliasi manual bila pernah digunakan.

Terapkan migration secara berurutan sebelum mengaktifkan backend dan mobile baru. Kuota awal seluruh promo tidak terbatas sampai admin mengisinya.
