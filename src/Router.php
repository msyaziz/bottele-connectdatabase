<?php
declare(strict_types=1);

final class Router
{
    private static string $currentUserName = '';
    private static int $currentUpdateId = 0;

    public static function handle(array $update): void
    {
        $updateId = (int) ($update['update_id'] ?? 0);
        if ($updateId <= 0) {
            return;
        }

        $isCallback = isset($update['callback_query']);
        if ($isCallback) {
            $cb = $update['callback_query'];
            $msg = $cb['message'] ?? [];
            $chat = $msg['chat'] ?? [];
            if (($chat['type'] ?? '') !== 'private') {
                return;
            }
            $from = $cb['from'] ?? [];
            $userId = (int) ($from['id'] ?? 0);
            $chatId = (int) ($chat['id'] ?? 0);
            $nama = self::extractName($from, $userId);
            $callbackId = (string) ($cb['id'] ?? '');
            $callbackData = (string) ($cb['data'] ?? '');
            $text = null;
        } elseif (isset($update['message'])) {
            $msg = $update['message'];
            $chat = $msg['chat'] ?? [];
            if (($chat['type'] ?? '') !== 'private') {
                return;
            }
            $from = $msg['from'] ?? [];
            $userId = (int) ($from['id'] ?? 0);
            $chatId = (int) ($chat['id'] ?? 0);
            $nama = self::extractName($from, $userId);
            $callbackId = '';
            $callbackData = '';
            $text = isset($msg['text']) ? trim((string) $msg['text']) : null;
        } else {
            return;
        }

        if ($userId <= 0 || $chatId <= 0) {
            return;
        }

        if (!Security::isAllowed($userId)) {
            if ($isCallback && $callbackId !== '') {
                Telegram::answerCallback($callbackId);
            }
            Telegram::send($chatId, 'Akses ditolak.');
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => $nama,
                'aksi' => 'akses_ditolak',
                'tabel' => null,
                'id' => null,
                'hasil' => 'gagal',
                'sebelum' => null,
                'sesudah' => null,
                'pesan' => 'Akses ditolak',
            ]);
            return;
        }

        StateStore::lock($userId);
        if (!Security::isNewUpdate($updateId)) {
            return;
        }

        self::$currentUserName = $nama;
        self::$currentUpdateId = $updateId;

        // 1. Teks berupa perintah: hapus state lama, mulai alur baru.
        if (!$isCallback && $text !== null && str_starts_with($text, '/')) {
            StateStore::clear($userId);
            $cmd = self::extractCommand($text);
            match ($cmd) {
                'insert' => InsertHandler::start($userId, $chatId),
                'update' => UpdateHandler::start($userId, $chatId),
                'delete' => DeleteHandler::start($userId, $chatId),
                'read' => ReadHandler::start($userId, $chatId),
                'trigger', 'trigerr' => TriggerHandler::start($userId, $chatId),
                default => self::sendMainMenu($userId, $chatId),
            };
            return;
        }

        // 2. callback_query: jawab callback, cocokkan sid dengan state.
        if ($isCallback) {
            Telegram::answerCallback($callbackId);
            $parts = explode(':', $callbackData, 3);
            $state = StateStore::get($userId);
            if ($state === null || count($parts) !== 3 || !hash_equals((string) ($state['sid'] ?? ''), $parts[1])) {
                Telegram::send($chatId, 'Tombol sudah kedaluwarsa. Ulangi perintah.');
                return;
            }
            match ($state['action'] ?? '') {
                'menu' => self::handleMenuCallback($userId, $chatId, $parts[0], $parts[2]),
                'insert' => InsertHandler::callback($userId, $chatId, $state, $parts[0], $parts[2]),
                'update' => UpdateHandler::callback($userId, $chatId, $state, $parts[0], $parts[2]),
                'delete' => DeleteHandler::callback($userId, $chatId, $state, $parts[0], $parts[2]),
                'read' => ReadHandler::callback($userId, $chatId, $state, $parts[0], $parts[2]),
                'trigger' => TriggerHandler::callback($userId, $chatId, $state, $parts[0], $parts[2]),
                default => Telegram::send($chatId, 'Tombol sudah kedaluwarsa. Ulangi perintah.'),
            };
            return;
        }

        // 3. Teks biasa dan ada state aktif: teruskan ke handler.
        if ($text !== null) {
            $state = StateStore::get($userId);
            if ($state !== null) {
                match ($state['action'] ?? '') {
                    'insert' => InsertHandler::text($userId, $chatId, $state, $text),
                    'update' => UpdateHandler::text($userId, $chatId, $state, $text),
                    'delete' => DeleteHandler::text($userId, $chatId, $state, $text),
                    'read' => ReadHandler::text($userId, $chatId, $state, $text),
                    'trigger' => TriggerHandler::text($userId, $chatId, $state, $text),
                    default => self::sendMainMenu($userId, $chatId),
                };
                return;
            }
        }

        // 4. Selain itu: kirim menu utama.
        self::sendMainMenu($userId, $chatId);
    }

    public static function userName(): string
    {
        return self::$currentUserName;
    }

    public static function updateId(): int
    {
        return self::$currentUpdateId;
    }

    public static function newSid(): string
    {
        return bin2hex(random_bytes(3));
    }

    public static function tableButtons(string $sid, bool $writableOnly): array
    {
        $tables = Repository::tables();
        $buttons = [];
        $row = [];
        foreach ($tables as $key => $def) {
            if ($writableOnly && !($def['writable'] ?? false)) {
                continue;
            }
            $row[] = [
                'text' => (string) $def['label'],
                'callback_data' => "t:{$sid}:{$key}",
            ];
            if (count($row) === 2) {
                $buttons[] = $row;
                $row = [];
            }
        }
        if ($row !== []) {
            $buttons[] = $row;
        }
        return $buttons;
    }

    public static function handleDbError(PDOException $e, string $action, string $table): string
    {
        if (!ErrorMapper::isExpectedUserError($e)) {
            Logger::error('Kesalahan database', [
                'aksi' => $action,
                'tabel' => $table,
                'code' => $e->getCode(),
                'driver_code' => $e->errorInfo[1] ?? null,
                'message' => $e->getMessage(),
            ]);
        }
        return ErrorMapper::message($e);
    }

    private static function sendMainMenu(int $userId, int $chatId, ?string $customText = null): void
    {
        $sid = self::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'menu',
            'table' => null,
            'step' => 'pick_menu',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        $text = $customText ?? implode("\n", [
            'Bot Pengelola Database Perpustakaan',
            '',
            'Silakan pilih menu di bawah ini:',
        ]);

        $buttons = [
            [
                ['text' => '➕ Tambah Data', 'callback_data' => "m:{$sid}:insert"],
                ['text' => '✏️ Ubah Data', 'callback_data' => "m:{$sid}:update"],
            ],
            [
                ['text' => '🗑️ Hapus Data', 'callback_data' => "m:{$sid}:delete"],
                ['text' => '📖 Lihat & Cari', 'callback_data' => "m:{$sid}:read"],
            ],
            [
                ['text' => '⚡ Trigger DB', 'callback_data' => "m:{$sid}:trigger"],
                ['text' => 'ℹ️ Bantuan', 'callback_data' => "m:{$sid}:help"],
            ],
        ];

        Telegram::send($chatId, $text, $buttons);
    }

    private static function handleMenuCallback(int $userId, int $chatId, string $type, string $value): void
    {
        if ($type !== 'm') {
            Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
            return;
        }

        StateStore::clear($userId);

        match ($value) {
            'insert' => InsertHandler::start($userId, $chatId),
            'update' => UpdateHandler::start($userId, $chatId),
            'delete' => DeleteHandler::start($userId, $chatId),
            'read' => ReadHandler::start($userId, $chatId),
            'trigger' => TriggerHandler::start($userId, $chatId),
            'help' => self::sendMainMenu(
                $userId,
                $chatId,
                implode("\n", [
                    'Panduan Singkat Bot Perpustakaan',
                    '',
                    '• Tekan salah satu tombol menu di bawah untuk mulai.',
                    '• Untuk membatalkan proses yang sedang berjalan, kirim /start atau perintah lain.',
                    '',
                    'Silakan pilih menu:',
                ])
            ),
            default => self::sendMainMenu($userId, $chatId),
        };
    }

    private static function extractCommand(string $text): string
    {
        if (preg_match('/^\/([a-zA-Z0-9_]+)(?:@[a-zA-Z0-9_]+)?(?:\s|$)/', $text, $m) === 1) {
            return strtolower($m[1]);
        }
        return '';
    }

    private static function extractName(array $from, int $userId): string
    {
        $full = trim((string) (($from['first_name'] ?? '') . ' ' . ($from['last_name'] ?? '')));
        if ($full !== '') {
            return $full;
        }
        $username = trim((string) ($from['username'] ?? ''));
        if ($username !== '') {
            return $username;
        }
        return (string) $userId;
    }
}
