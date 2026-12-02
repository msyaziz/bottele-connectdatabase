<?php
declare(strict_types=1);

final class Security
{
    private const MAX_TRACKED_UPDATES = 1000;
    private const UPDATE_TTL_SECONDS = 86400;

    public static function validSecret(?string $header): bool
    {
        $secret = Config::get('WEBHOOK_SECRET', '');
        if ($secret === '' || $header === null || $header === '') {
            return false;
        }
        return hash_equals($secret, $header);
    }

    public static function isAllowed(int $userId): bool
    {
        if ($userId <= 0) {
            return false;
        }
        return in_array($userId, Config::allowedIds(), true);
    }

    public static function isNewUpdate(int $updateId): bool
    {
        if ($updateId <= 0) {
            return false;
        }

        $dir = dirname(__DIR__) . '/storage/cache';
        if (!is_dir($dir)) {
            @mkdir($dir, 0750, true);
        }

        $path = $dir . '/updates.json';
        $fp = @fopen($path, 'c+');
        if ($fp === false) {
            Logger::error('Gagal membuka file updates.json');
            return false;
        }

        try {
            if (!flock($fp, LOCK_EX)) {
                Logger::error('Gagal lock updates.json');
                return false;
            }

            $raw = stream_get_contents($fp);
            $updates = [];
            if (is_string($raw) && $raw !== '') {
                $decoded = json_decode($raw, true);
                if (is_array($decoded)) {
                    $updates = $decoded;
                }
            }

            $now = time();
            $cutoff = $now - self::UPDATE_TTL_SECONDS;
            foreach ($updates as $id => $ts) {
                if ((int) $ts < $cutoff) {
                    unset($updates[$id]);
                }
            }

            $key = (string) $updateId;
            if (isset($updates[$key])) {
                return false;
            }

            $updates[$key] = $now;
            if (count($updates) > self::MAX_TRACKED_UPDATES) {
                $updates = array_slice($updates, -self::MAX_TRACKED_UPDATES, null, true);
            }

            $json = json_encode($updates, JSON_UNESCAPED_SLASHES);
            if ($json !== false) {
                ftruncate($fp, 0);
                rewind($fp);
                fwrite($fp, $json);
                fflush($fp);
            }

            return true;
        } finally {
            flock($fp, LOCK_UN);
            fclose($fp);
        }
    }
}
