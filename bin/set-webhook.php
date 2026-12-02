<?php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit;
}

require_once __DIR__ . '/../src/bootstrap.php';

$appUrl = rtrim(Config::get('APP_URL'), '/');
$secret = Config::get('WEBHOOK_SECRET');
if ($secret === '') {
    fwrite(STDERR, "WEBHOOK_SECRET di .env belum diisi.\n");
    exit(1);
}

$setRes = Telegram::call('setWebhook', [
    'url' => $appUrl . '/webhook.php',
    'secret_token' => $secret,
    'allowed_updates' => ['message', 'callback_query'],
    'max_connections' => 5,
]);

echo "setWebhook:\n";
echo json_encode($setRes, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";

$infoRes = Telegram::call('getWebhookInfo', []);
echo "getWebhookInfo:\n";
echo json_encode($infoRes, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . "\n";

exit(($setRes['ok'] ?? false) && ($infoRes['ok'] ?? false) ? 0 : 1);
