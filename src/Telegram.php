<?php
declare(strict_types=1);

final class Telegram
{
    public static function call(string $method, array $params): array
    {
        $token = Config::get('BOT_TOKEN');
        $url = 'https://api.telegram.org/bot' . $token . '/' . $method;
        $payload = json_encode($params, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        if ($payload === false) {
            Logger::error('Gagal encode JSON untuk Telegram', ['method' => $method]);
            return ['ok' => false, 'description' => 'JSON encode error'];
        }

        $ch = curl_init($url);
        if ($ch === false) {
            Logger::error('Gagal inisialisasi cURL', ['method' => $method]);
            return ['ok' => false, 'description' => 'cURL init failed'];
        }

        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $payload,
            CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_CONNECTTIMEOUT => 5,
            CURLOPT_TIMEOUT => 10,
        ]);

        $raw = curl_exec($ch);
        $errno = curl_errno($ch);
        $err = curl_error($ch);
        $httpCode = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);

        if ($raw === false || $errno !== 0) {
            Logger::error('Koneksi ke Telegram gagal', [
                'method' => $method,
                'errno' => $errno,
                'error' => $err,
            ]);
            return ['ok' => false, 'description' => $err !== '' ? $err : 'cURL error'];
        }

        $decoded = json_decode((string) $raw, true);
        if (!is_array($decoded)) {
            Logger::error('Respons Telegram bukan JSON valid', [
                'method' => $method,
                'http_code' => $httpCode,
            ]);
            return ['ok' => false, 'description' => 'Invalid JSON response'];
        }

        if (!($decoded['ok'] ?? false)) {
            Logger::error('Telegram API mengembalikan gagal', [
                'method' => $method,
                'http_code' => $httpCode,
                'error_code' => $decoded['error_code'] ?? null,
                'description' => $decoded['description'] ?? null,
            ]);
        }

        return $decoded;
    }

    public static function send(int $chatId, string $text, array $buttons = []): void
    {
        if (mb_strlen($text, 'UTF-8') > 4000) {
            $text = mb_substr($text, 0, 3997, 'UTF-8') . '...';
        }

        $params = [
            'chat_id' => $chatId,
            'text' => $text,
        ];

        if ($buttons !== []) {
            $params['reply_markup'] = [
                'inline_keyboard' => $buttons,
            ];
        }

        self::call('sendMessage', $params);
    }

    public static function answerCallback(string $id): void
    {
        if ($id === '') {
            return;
        }
        self::call('answerCallbackQuery', ['callback_query_id' => $id]);
    }
}
