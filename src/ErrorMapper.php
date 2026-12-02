<?php
declare(strict_types=1);

final class ErrorMapper
{
    public static function message(PDOException $e): string
    {
        $sqlState = (string) ($e->errorInfo[0] ?? $e->getCode());
        $driverCode = (int) ($e->errorInfo[1] ?? 0);
        $driverMsg = trim((string) ($e->errorInfo[2] ?? ''));

        if ($sqlState === '45000' || $driverCode === 1644) {
            return $driverMsg !== '' ? $driverMsg : 'Aksi ditolak oleh aturan database.';
        }

        if ($driverCode === 2002 || (int) $e->getCode() === 2002 || str_contains($e->getMessage(), '[2002]')) {
            return 'Database tidak dapat dihubungi.';
        }

        return match ($driverCode) {
            1062 => 'Kode buku sudah dipakai.',
            1451 => 'Data sudah punya riwayat, tidak bisa dihapus.',
            1452 => 'ID pemasok atau ID buku tidak ditemukan.',
            4025 => 'Nilai tidak diizinkan.',
            1264, 1406 => 'Nilai terlalu besar atau terlalu panjang.',
            default => 'Terjadi kesalahan sistem.',
        };
    }

    public static function isExpectedUserError(PDOException $e): bool
    {
        $sqlState = (string) ($e->errorInfo[0] ?? $e->getCode());
        $driverCode = (int) ($e->errorInfo[1] ?? 0);

        if ($sqlState === '45000' || $driverCode === 1644) {
            return true;
        }

        return in_array($driverCode, [1062, 1451, 1452, 4025, 1264, 1406], true);
    }
}
