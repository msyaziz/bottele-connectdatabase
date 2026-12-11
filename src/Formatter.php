<?php
declare(strict_types=1);

final class Formatter
{
    private const BULAN = [
        1 => 'Jan', 2 => 'Feb', 3 => 'Mar', 4 => 'Apr',
        5 => 'Mei', 6 => 'Jun', 7 => 'Jul', 8 => 'Agu',
        9 => 'Sep', 10 => 'Okt', 11 => 'Nov', 12 => 'Des',
    ];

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
        $label = strtoupper((string) ($tables[$t]['label'] ?? $t));
        $totalPages = max(1, (int) ceil($total / max(1, $pageSize)));

        $headerLines = ["📋 DAFTAR $label"];
        if ($query !== null && trim($query) !== '') {
            $headerLines[] = '🔍 Pencarian: "' . trim($query) . '"';
        }

        if ($rows === []) {
            $headerLines[] = '━━━━━━━━━━━━━━━━━━━━━━';
            $headerLines[] = 'Tidak ada data ditemukan.';
            return implode("\n", $headerLines);
        }

        $headerLines[] = "📄 Halaman $page/$totalPages · Total $total data";
        $headerLines[] = '━━━━━━━━━━━━━━━━━━━━━━';

        $blocks = [];
        foreach ($rows as $row) {
            $blocks[] = self::record($t, $row);
        }

        $text = implode("\n", $headerLines) . "\n\n" . implode("\n\n──────────────────────\n\n", $blocks);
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
        $status = (string) ($r['status'] ?? '-');
        $badge = $status === 'AKTIF' ? '🟢' : '⚪';
        return implode("\n", [
            "👤 #{$r['id_anggota']} · {$r['nama_anggota']} ($badge $status)",
            '├ Telepon : ' . self::val($r['telepon'] ?? null),
            '├ Alamat  : ' . self::val($r['alamat'] ?? null),
            '└ Daftar  : ' . self::formatDate($r['tanggal_daftar'] ?? null),
        ]);
    }

    private static function formatBuku(array $r): string
    {
        return implode("\n", [
            "📖 #{$r['id_buku']} · {$r['judul']}",
            "├ Kode     : {$r['kode_buku']}",
            "├ Penulis  : {$r['pengarang']} ({$r['penerbit']}, {$r['tahun_terbit']})",
            "├ Kategori : {$r['kategori']}",
            "└ Stok     : {$r['stok_tersedia']} tersedia / {$r['stok_total']} total (min: {$r['stok_minimum']})",
        ]);
    }

    private static function formatPemasok(array $r): string
    {
        return implode("\n", [
            "🚚 #{$r['id_pemasok']} · {$r['nama_pemasok']}",
            '├ Telepon : ' . self::val($r['telepon'] ?? null),
            '└ Alamat  : ' . self::val($r['alamat'] ?? null),
        ]);
    }

    private static function formatPengadaan(array $r): string
    {
        $pemasok = '#' . $r['id_pemasok'] . (!empty($r['nama_pemasok']) ? ' ' . $r['nama_pemasok'] : '');
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        $tanggal = self::formatDate($r['tanggal'] ?? null);

        return implode("\n", [
            "📦 #{$r['id_pengadaan']} · Pengadaan ($tanggal)",
            "├ Pemasok : $pemasok",
            "├ Buku    : $buku",
            "├ Jumlah  : {$r['jumlah']} eks × " . self::rupiah($r['harga_beli'] ?? null),
            '└ Total   : ' . self::rupiah($r['total'] ?? null),
        ]);
    }

    private static function formatPeminjaman(array $r): string
    {
        $anggota = '#' . $r['id_anggota'] . (!empty($r['nama_anggota']) ? ' ' . $r['nama_anggota'] : '');
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        $status = (string) ($r['status'] ?? '-');
        $badge = $status === 'DIKEMBALIKAN' ? '✅' : '🕒';

        return implode("\n", [
            "📚 #{$r['id_peminjaman']} · $badge $status",
            "├ Anggota     : $anggota",
            "├ Buku        : $buku",
            '├ Pinjam      : ' . self::formatDate($r['tanggal_pinjam'] ?? null),
            '├ Jatuh tempo : ' . self::formatDate($r['tanggal_jatuh_tempo'] ?? null),
            '├ Kembali     : ' . self::formatDate($r['tanggal_kembali'] ?? null),
            '└ Denda       : ' . self::rupiah($r['denda'] ?? null),
        ]);
    }

    private static function formatMutasi(array $r): string
    {
        $buku = '#' . $r['id_buku'] . (!empty($r['judul_buku']) ? ' ' . $r['judul_buku'] : '');
        $jenis = (string) ($r['jenis'] ?? '-');
        $icon = match ($jenis) {
            'PENGADAAN' => '📥',
            'PINJAM' => '📤',
            'KEMBALI' => '🔁',
            default => '🔄',
        };

        $sebelum = (int) ($r['stok_sebelum'] ?? 0);
        $sesudah = (int) ($r['stok_sesudah'] ?? 0);
        $delta = self::delta($sebelum, $sesudah);

        $refParts = [];
        if (!empty($r['id_pengadaan'])) {
            $refParts[] = 'Pengadaan #' . $r['id_pengadaan'];
        }
        if (!empty($r['id_peminjaman'])) {
            $refParts[] = 'Peminjaman #' . $r['id_peminjaman'];
        }
        $ref = $refParts !== [] ? implode(', ', $refParts) : '-';

        return implode("\n", [
            "$icon #{$r['id_mutasi']} · $jenis",
            '├ Waktu  : ' . self::formatDate($r['tanggal'] ?? null),
            "├ Buku   : $buku",
            "├ Stok   : $sebelum → $sesudah ($delta)",
            "└ Sumber : $ref",
        ]);
    }

    private static function formatDate(mixed $value): string
    {
        $raw = self::val($value);
        if ($raw === '-') {
            return '-';
        }
        $ts = strtotime($raw);
        if ($ts === false) {
            return $raw;
        }
        $day = date('d', $ts);
        $month = self::BULAN[(int) date('n', $ts)] ?? date('m', $ts);
        $year = date('Y', $ts);
        $time = date('H:i', $ts);
        return "$day $month $year, $time";
    }

    public static function rupiah(mixed $value): string
    {
        if ($value === null || $value === '') {
            return '-';
        }
        $num = (float) $value;
        $hasCents = abs($num - round($num)) > 0.001;
        return 'Rp ' . number_format($num, $hasCents ? 2 : 0, ',', '.');
    }

    public static function delta(int $before, int $after): string
    {
        $diff = $after - $before;
        return ($diff > 0 ? '+' : '') . $diff;
    }
}
