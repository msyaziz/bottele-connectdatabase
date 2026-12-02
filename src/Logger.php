<?php
declare(strict_types=1);

final class Logger
{
    public static function error(string $msg, array $ctx = []): void
    {
        $record = [
            'waktu' => date('Y-m-d H:i:s'),
            'pesan' => self::redactString($msg),
            'konteks' => self::redact($ctx),
        ];
        self::writeLine('app-' . date('Y-m-d') . '.log', $record);
    }

    public static function activity(array $entry): void
    {
        $normalized = [
            'waktu' => $entry['waktu'] ?? date('Y-m-d H:i:s'),
            'telegram_id' => $entry['telegram_id'] ?? null,
            'nama' => $entry['nama'] ?? null,
            'aksi' => $entry['aksi'] ?? null,
            'tabel' => $entry['tabel'] ?? null,
            'id' => $entry['id'] ?? null,
            'hasil' => $entry['hasil'] ?? null,
            'sebelum' => $entry['sebelum'] ?? null,
            'sesudah' => $entry['sesudah'] ?? null,
            'pesan' => $entry['pesan'] ?? null,
        ];
        $sanitized = self::redact($normalized);
        self::writeLine('aktivitas-' . date('Y-m-d') . '.log', $sanitized);
    }

    private static function writeLine(string $filename, array $payload): void
    {
        $dir = dirname(__DIR__) . '/storage/logs';
        if (!is_dir($dir)) {
            @mkdir($dir, 0750, true);
        }
        $json = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        if ($json === false) {
            $json = '{"waktu":"' . date('Y-m-d H:i:s') . '","pesan":"Gagal encode log"}';
        }
        @file_put_contents($dir . '/' . $filename, $json . "\n", FILE_APPEND | LOCK_EX);
    }

    private static function redact(mixed $value): mixed
    {
        if (is_array($value)) {
            $out = [];
            foreach ($value as $k => $v) {
                if (is_string($k) && preg_match('/token|secret|pass|password|authorization/i', $k) === 1) {
                    $out[$k] = '[REDACTED]';
                } else {
                    $out[$k] = self::redact($v);
                }
            }
            return $out;
        }
        if (is_string($value)) {
            return self::redactString($value);
        }
        return $value;
    }

    private static function redactString(string $text): string
    {
        $secrets = [];
        foreach (['BOT_TOKEN', 'WEBHOOK_SECRET', 'DB_PASS'] as $key) {
            try {
                $val = Config::get($key, '');
                if ($val !== '') {
                    $secrets[] = $val;
                }
            } catch (Throwable) {
            }
        }
        if ($secrets !== []) {
            $text = str_replace($secrets, '[REDACTED]', $text);
        }
        return (string) preg_replace('/bot\d+:[A-Za-z0-9_-]{20,}/', 'bot[REDACTED]', $text);
    }
}
