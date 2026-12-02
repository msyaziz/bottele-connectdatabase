<?php
declare(strict_types=1);

final class Formatter
{
    public static function record(string $t, array $row): string
    {
        return match ($t) {
            'anggota' => self::formatAnggota($row),
            'buku' => self::formatBuku($row),
            'pemasok' => self::formatPemasok($row),
            'pengadaan' => self::formatPengadaan($row),
            'peminjaman' => self::formatPeminjaman($row),
            'mutasi_stok_buku' => self::formatMutasi($row),
            default => 'Data tidak dikenal.',
        };
    }

    public static function page(string $t, array $rows, int $page, int $total, int $pageSize, ?string $query): string
    {
        $tables = Repository::tables();
        $label = $tables[$t]['label'] ?? $t;
        $totalPages = max(1, (int) ceil($total / max(1, $pageSize)));

        $header = "Daftar $label";
        if ($query !== null && trim($query) !== '') {
            $header .= ' (pencarian: "' . trim($query) . '")';
        }

        if ($rows === []) {
            return "$header\nTidak ada data ditemukan.";
        }

        $header .= "\nHalaman $page/$totalPages · Total: $total data\n";
        $blocks = [];
        foreach ($rows as $row) {
            $blocks[] = self::record($t, $row);
        }

        $text = $header . "\n" . implode("\n\n", $blocks);
        if (mb_strlen($text, 'UTF-8') > 4000) {
            $text = mb_substr($text, 0, 3997, 'UTF-8') . '...';
        }
        return $text;
    }

    public static function val(mixed $value): string
    {
        if ($value === null || $value === '') {
            return '-';
        }
        return (string) $value;
    }

    private static function formatAnggota(array $r): string
    {
        return implode("\n", [
            '#' . $r['id_anggota'] . ' · ' . $r['nama_anggota'],
            'Telepon: ' . self::val($r['telepon'] ?? null),
            'Alamat: ' . self::val($r['alamat'] ?? null),
            'Daftar: ' . self::val($r['tanggal_daftar'] ?? null) . ' | Status: ' . self::val($r['status'] ?? null),
        ]);
    }

    private static function formatBuku(array $r): string
    {
        return implode("\n", [
            '#' . $r['id_buku'] . ' · [' . $r['kode_buku'] . '] ' . $r['judul'],
            'Pengarang: ' . $r['pengarang'] . ' | Penerbit: ' . $r['penerbit'],
            'Tahun: ' . $r['tahun_terbit'] . ' | Kategori: ' . $r['kategori'],
            'Stok tersedia/total: ' . $r['stok_tersedia'] . '/' . $r['stok_total'] . ' (min: ' . $r['stok_minimum'] . ')',
        ]);
    }

    private static function formatPemasok(array $r): string
    {
        return implode("\n", [
            '#' . $r['id_pemasok'] . ' · ' . $r['nama_pemasok'],
            'Telepon: ' . self::val($r['telepon'] ?? null),
            'Alamat: ' . self::val($r['alamat'] ?? null),
        ]);
    }

    private static function formatPengadaan(array $r): string
    {
        $pemasok = '#' . $r['id_pemasok'] . (!empty($r['nama_pemasok']) ? ' ' . $r['nama_pemasok'] : '');
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        return implode("\n", [
            '#' . $r['id_pengadaan'] . ' · Tanggal: ' . self::val($r['tanggal'] ?? null),
            'Pemasok: ' . $pemasok,
            'Buku: ' . $buku,
            'Jumlah: ' . $r['jumlah'] . ' | Harga: ' . $r['harga_beli'] . ' | Total: ' . self::val($r['total'] ?? null),
        ]);
    }

    private static function formatPeminjaman(array $r): string
    {
        $anggota = '#' . $r['id_anggota'] . (!empty($r['nama_anggota']) ? ' ' . $r['nama_anggota'] : '');
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        return implode("\n", [
            '#' . $r['id_peminjaman'] . ' · Status: ' . self::val($r['status'] ?? null),
            'Anggota: ' . $anggota,
            'Buku: ' . $buku,
            'Pinjam: ' . self::val($r['tanggal_pinjam'] ?? null) . ' | Jatuh tempo: ' . self::val($r['tanggal_jatuh_tempo'] ?? null),
            'Kembali: ' . self::val($r['tanggal_kembali'] ?? null) . ' | Denda: ' . self::val($r['denda'] ?? null),
        ]);
    }

    private static function formatMutasi(array $r): string
    {
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        $refParts = [];
        if (!empty($r['id_pengadaan'])) {
            $refParts[] = 'Pengadaan #' . $r['id_pengadaan'];
        }
        if (!empty($r['id_peminjaman'])) {
            $refParts[] = 'Peminjaman #' . $r['id_peminjaman'];
        }
        $ref = $refParts !== [] ? implode(', ', $refParts) : '-';

        return implode("\n", [
            '#' . $r['id_mutasi'] . ' · ' . $r['jenis'] . ' (' . self::val($r['tanggal'] ?? null) . ')',
            'Buku: ' . $buku,
            'Jumlah: ' . $r['jumlah'] . ' | Stok: ' . $r['stok_sebelum'] . ' → ' . $r['stok_sesudah'],
            'Sumber: ' . $ref,
        ]);
    }
}
