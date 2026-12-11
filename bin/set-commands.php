<?php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit;
}

require_once __DIR__ . '/../src/bootstrap.php';

$res = Telegram::call('setMyCommands', [
    'scope' => ['type' => 'all_private_chats'],
    'commands' => [
        ['command' => 'start',  'description' => 'Mulai dan bantuan'],
        ['command' => 'insert', 'description' => 'Tambah data baru'],
        ['command' => 'update', 'description' => 'Ubah data'],
        ['command' => 'delete', 'description' => 'Hapus data'],
        ['command' => 'read',    'description' => 'Lihat dan cari data'],
        ['command' => 'trigger', 'description' => 'Jalankan menu trigger '],
    ],
]);

echo "setMyCommands:\n";
echo json_encode($res, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";

exit(($res['ok'] ?? false) ? 0 : 1);
