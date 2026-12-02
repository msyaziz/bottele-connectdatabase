<?php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit;
}

require_once __DIR__ . '/../src/bootstrap.php';

$res = Telegram::call('deleteWebhook', []);
echo "deleteWebhook:\n";
echo json_encode($res, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";

exit(($res['ok'] ?? false) ? 0 : 1);
