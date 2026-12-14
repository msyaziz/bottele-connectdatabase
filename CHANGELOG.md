# Riwayat Perubahan & Konteks Pengembangan

Dokumen ini merangkum seluruh perubahan kode dari implementasi awal sesuai PRD hingga kondisi terkini repositori, beserta **konteks dan alasan** di balik setiap revisi.

---

## Ringkasan Perbandingan: PRD Awal vs Kondisi Terkini

| Aspek | PRD Awal (`de5e53e`) | Kondisi Terkini (`fe189d6`) |
|---|---|---|
| Perintah bot | `/start`, `/insert`, `/update`, `/delete`, `/read` | Ditambah **`/trigger`** (dan alias **`/trigerr`**) |
| Konfirmasi sebelum aksi | Tidak ada tombol konfirmasi (langsung simpan/hapus) | Khusus `/trigger`, ada konfirmasi akhir (`✅ Setuju & Lanjutkan` / `❌ Batal`) beserta daftar tabel yang terpengaruh |
| Tampilan daftar `/read` | Teks polos rapat per baris | Format kartu terstruktur dengan pemisah, ikon, tanggal Indonesia, format Rupiah, dan selisih stok |
| File database di repo | Hanya `database/001_constraints.sql` (dump `.sql` di-ignore) | Memuat dump penuh `database/db_perpustakaan_latihan.sql` secara langsung |
| Aturan teknis inti | PHP 8.2+ native tanpa dependensi, PDO prepared statement, tanpa `parse_mode`, tanpa memanggil stored procedure, stok hanya diubah oleh trigger | **Tetap dipertahankan sepenuhnya** |

---

## Kronologi Perubahan & Konteksnya

### 1. Implementasi Awal Sesuai PRD (`de5e53e` · 2 Des 2026)

**Apa yang dibuat:**
- Struktur proyek PHP 8.2+ native tanpa Composer, framework, atau library eksternal: `.env.example`, `.gitignore`, `storage/cache/.gitkeep`, `storage/logs/.gitkeep`, dan `database/001_constraints.sql`.
- Entrypoint webhook `public/webhook.php` dan skrip utilitas Telegram `bin/set-webhook.php`, `bin/delete-webhook.php`, `bin/set-commands.php`.
- Infrastruktur inti di `src/`: `bootstrap.php`, `Config.php`, `Database.php`, `Logger.php` (log harian JSON + redaksi rahasia), `Telegram.php` (cURL POST JSON tanpa `parse_mode`), `Security.php` (validasi secret token, whitelist `ALLOWED_TELEGRAM_IDS`, deduplikasi `update_id`), dan `StateStore.php` (state file JSON + `flock`, TTL 15 menit).
- Lapisan data & validasi: `tables.php`, `Validator.php`, `Repository.php`, `Formatter.php`, `ErrorMapper.php`.
- Routing dan handler CRUD: `Router.php`, `InsertHandler.php`, `UpdateHandler.php`, `DeleteHandler.php`, dan `ReadHandler.php`.

**Konteks / alasan:**
- Membangun bot Telegram yang ringan untuk dijalankan di STB ARM64 (RAM 2 GB) lewat Nginx, PHP-FPM `ondemand`, MariaDB lokal, dan Cloudflare Tunnel, dengan seluruh logika stok diserahkan ke trigger MariaDB pada tabel `pengadaan`.

---

### 2. Penyertaan Dump Database Penuh (`b8cdd9e` · 8 Des 2026 & `29803b5` · 11 Des 2026)

**Apa yang berubah:**
- Menghapus `database/001_constraints.sql`.
- Menghapus aturan ignore `database/*.sql` di `.gitignore` dan memasukkan `database/db_perpustakaan_latihan.sql` ke repositori.

**Konteks / alasan:**
- Pada awal proyek, file dump asli belum berada di repositori. Setelah dump lengkap database tersedia (berisi struktur 6 tabel, data contoh, 3 stored procedure, dan 3 trigger `pengadaan`), file tersebut dimasukkan agar skema dan definisi trigger aktual menjadi acuan langsung saat pengembangan maupun deployment.

---

### 3. Penambahan Menu `/trigger` & Perapian Tampilan `/read` (`29803b5` · 11 Des 2026)

**Apa yang berubah:**
- Menambahkan `src/Handlers/TriggerHandler.php` untuk menjalankan 3 trigger di `database/db_perpustakaan_latihan.sql`:
  - `trg_pengadaan_tambah_stok` (`AFTER INSERT ON pengadaan`)
  - `trg_pengadaan_ubah_stok` (`AFTER UPDATE ON pengadaan`)
  - `trg_pengadaan_kurangi_stok` (`BEFORE DELETE ON pengadaan`)
- Menghubungkan `/trigger` (dan alias `/trigerr`) di `src/bootstrap.php`, `src/Router.php`, serta mendaftarkannya ke menu `/` pada `bin/set-commands.php`.
- Menambahkan helper hanya-baca `Repository::findMutasiByPengadaan()` di `src/Repository.php`.
- Memperbarui `src/Formatter.php` dengan pemisah kartu, ikon status/jenis, format tanggal Indonesia (`02 Des 2026, 15:23`), helper `rupiah()`, dan helper `delta()`.

**Konteks / alasan:**
- **Alasan penambahan `/trigger`:** Pemilik membutuhkan satu menu khusus agar ketiga trigger database bisa dipilih, diuji, dan didemonstrasikan langsung melalui Telegram dengan alur isi parameter → konfirmasi akhir → hasil eksekusi, tetap mematuhi aturan bahwa PHP hanya melakukan `INSERT`/`UPDATE`/`DELETE` pada `pengadaan` (bukan mengubah stok atau mutasi secara manual).
- **Alasan perapian `Formatter.php`:** Tampilan `/read` sebelumnya (terutama pada `mutasi_stok_buku`) berupa teks rapat tanpa pemisah sehingga antar-record sulit dibedakan saat dibaca di layar chat Telegram.

---

### 4. Penyederhanaan Gaya Teks Menu & Output Trigger (`59aacfe` · 11 Des 2026)

**Apa yang berubah:**
- Mengubah format pesan di `src/Handlers/TriggerHandler.php` dari gaya garis kotak (`━━━`, `├`, `└`, padding spasi, dan judul huruf kapital semua) menjadi teks poin biasa (`• Label: Nilai`) yang ringkas.
- Menyeragamkan label tombol pilihan awal di `/trigger` menjadi `Tambah Stok (Insert)`, `Ubah Stok (Update)`, dan `Kurangi Stok (Delete)`.
- Menyederhanakan teks daftar perintah `/trigger` dan `/start` di `Router::sendHelp()` (`src/Router.php`), serta memperbarui `database/db_perpustakaan_latihan.sql`.

**Konteks / alasan:**
- Telegram menggunakan font proporsional (bukan monospace), sehingga perataan titik dua berbasis spasi dan dekorasi garis `━━━`/`├`/`└` justru terlihat kurang rapi di aplikasi chat. Format teks biasa dengan poin `•` lebih bersih, ringan, dan mudah dibaca di mobile maupun desktop.

---

### 5. Konfirmasi Dampak Tabel & Feedback Per Tabel pada `/trigger` (`fe189d6` · 11 Des 2026)

**Apa yang berubah:**
- Memperbarui tahap `confirm_exec` di `src/Handlers/TriggerHandler.php` untuk menampilkan:
  1. **`Data yang Anda isi:`** — seluruh parameter yang telah diinput pengguna.
  2. **`Tabel yang akan terpengaruh:`** — dampak perkiraan pada `pengadaan`, `buku` (`stok_tersedia` & `stok_total`), dan `mutasi_stok_buku` (termasuk ID mutasi yang akan berubah/terhapus).
  3. Pertanyaan **`Apakah Anda setuju untuk melanjutkan?`** dengan tombol **`✅ Setuju & Lanjutkan`** dan **`❌ Batal`**.
- Memperbarui pesan hasil setelah trigger selesai (`executeTrigger()`) menjadi **`✅ Feedback Trigger <nama>:`** dengan seksi **`Hasil perubahan per tabel:`** untuk `pengadaan`, `buku`, dan `mutasi_stok_buku` berdasarkan kondisi nyata di database setelah commit.

**Konteks / alasan:**
- Karena satu aksi pada `pengadaan` memicu perubahan berantai pada beberapa tabel sekaligus lewat trigger, pengguna perlu melihat terlebih dahulu **apa saja yang telah diisi** dan **tabel mana saja yang akan terdampak** sebelum memberi persetujuan. Setelah disetujui, pengguna juga mendapat feedback transparan mengenai perubahan nyata pada tiap tabel.
