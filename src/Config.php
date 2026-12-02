<?php
declare(strict_types=1);

final class Config
{
    private static array $data = [];

    public static function load(string $path): void
    {
        $lines = @file($path, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
        if ($lines === false) {
            throw new RuntimeException('File .env tidak terbaca');
        }
        foreach ($lines as $line) {
            $line = trim($line);
            if ($line === '' || $line[0] === '#' || !str_contains($line, '=')) {
                continue;
            }
            [$key, $value] = explode('=', $line, 2);
            self::$data[trim($key)] = trim($value);
        }
    }

    public static function get(string $key, ?string $default = null): string
    {
        return self::$data[$key] ?? $default
            ?? throw new RuntimeException("Konfigurasi $key belum diisi");
    }

    public static function allowedIds(): array
    {
        $ids = array_map('trim', explode(',', self::get('ALLOWED_TELEGRAM_IDS', '')));
        return array_map('intval', array_filter($ids, 'ctype_digit'));
    }
}
