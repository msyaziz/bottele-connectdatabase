<?php
declare(strict_types=1);

require_once __DIR__ . '/../src/bootstrap.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    exit;
}
if (!Security::validSecret($_SERVER['HTTP_X_TELEGRAM_BOT_API_SECRET_TOKEN'] ?? null)) {
    http_response_code(401);
    exit;
}

$raw = file_get_contents('php://input', false, null, 0, 1048576);
$update = json_decode((string) $raw, true);

if (is_array($update)) {
    try {
        Router::handle($update);
    } catch (Throwable $e) {
        Logger::error($e->getMessage(), ['file' => $e->getFile(), 'line' => $e->getLine()]);
    }
}
http_response_code(200);
