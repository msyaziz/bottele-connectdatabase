-- Jalankan SATU KALI memakai root, setelah import dan backup.
ALTER TABLE buku             CONVERT TO CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
ALTER TABLE pengadaan        CONVERT TO CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
ALTER TABLE peminjaman       CONVERT TO CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
ALTER TABLE mutasi_stok_buku CONVERT TO CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

ALTER TABLE buku
  ADD CONSTRAINT chk_buku_stok     CHECK (stok_total >= 0 AND stok_tersedia >= 0 AND stok_tersedia <= stok_total),
  ADD CONSTRAINT chk_buku_stok_min CHECK (stok_minimum >= 0),
  ADD CONSTRAINT chk_buku_tahun    CHECK (tahun_terbit BETWEEN 1000 AND 2100);

ALTER TABLE pengadaan
  ADD CONSTRAINT chk_pengadaan_jumlah CHECK (jumlah > 0),
  ADD CONSTRAINT chk_pengadaan_harga  CHECK (harga_beli > 0);

ALTER TABLE peminjaman
  ADD CONSTRAINT chk_peminjaman_denda CHECK (denda >= 0);

ALTER TABLE mutasi_stok_buku
  ADD CONSTRAINT chk_mutasi_nilai CHECK (jumlah > 0 AND stok_sebelum >= 0 AND stok_sesudah >= 0);
