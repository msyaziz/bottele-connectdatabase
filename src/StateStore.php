<?php
declare(strict_types=1);

final class StateStore
{
    /** @var array<int, resource> */
    private static array $locks = [];

    public static function lock(int $userId): void
    {
        if (isset(self::$locks[$userId])) {
            return;
        }

        $dir = self::cacheDir();
        $lockFile = $dir . '/lock_' . $userId . '.lock';
        $fp = @fopen($lockFile, 'c+');
        if ($fp === false) {
            throw new RuntimeException('Gagal membuka file lock pengguna');
        }

        if (!flock($fp, LOCK_EX)) {
            fclose($fp);
            throw new RuntimeException('Gagal mengunci state pengguna');
        }

        self::$locks[$userId] = $fp;
    }

    public static function get(int $userId): ?array
    {
        $path = self::statePath($userId);
        if (!is_file($path)) {
            return null;
        }

        $raw = @file_get_contents($path);
        if ($raw === false || $raw === '') {
            return null;
        }

        $state = json_decode($raw, true);
        if (!is_array($state)) {
            @unlink($path);
            return null;
        }

        $ttlMinutes = max(1, (int) Config::get('STATE_TTL_MINUTES', '15'));
        $updatedAt = (int) ($state['updated_at'] ?? 0);
        if ($updatedAt <= 0 || (time() - $updatedAt) > ($ttlMinutes * 60)) {
            @unlink($path);
            return null;
        }

        return $state;
    }

    public static function put(int $userId, array $state): void
    {
        self::cacheDir();
        $state['updated_at'] = time();
        $json = json_encode($state, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        if ($json === false) {
            throw new RuntimeException('Gagal encode state percakapan');
        }
        $path = self::statePath($userId);
        if (@file_put_contents($path, $json, LOCK_EX) === false) {
            throw new RuntimeException('Gagal menyimpan state percakapan');
        }
    }

    public static function clear(int $userId): void
    {
        $path = self::statePath($userId);
        if (is_file($path)) {
            @unlink($path);
        }
    }

    private static function cacheDir(): string
    {
        $dir = dirname(__DIR__) . '/storage/cache';
        if (!is_dir($dir)) {
            @mkdir($dir, 0750, true);
        }
        return $dir;
    }

    private static function statePath(int $userId): string
    {
        return self::cacheDir() . '/state_' . $userId . '.json';
    }
}
