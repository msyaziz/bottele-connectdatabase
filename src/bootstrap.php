<?php
declare(strict_types=1);

require_once __DIR__ . '/Config.php';
require_once __DIR__ . '/Logger.php';
require_once __DIR__ . '/Database.php';
require_once __DIR__ . '/Telegram.php';
require_once __DIR__ . '/Security.php';
require_once __DIR__ . '/StateStore.php';
require_once __DIR__ . '/Validator.php';
require_once __DIR__ . '/Repository.php';
require_once __DIR__ . '/Formatter.php';
require_once __DIR__ . '/ErrorMapper.php';
require_once __DIR__ . '/Router.php';
require_once __DIR__ . '/Handlers/InsertHandler.php';
require_once __DIR__ . '/Handlers/UpdateHandler.php';
require_once __DIR__ . '/Handlers/DeleteHandler.php';
require_once __DIR__ . '/Handlers/ReadHandler.php';
require_once __DIR__ . '/Handlers/TriggerHandler.php';

ini_set('display_errors', '0');
error_reporting(E_ALL);
mb_internal_encoding('UTF-8');

Config::load(__DIR__ . '/../.env');
date_default_timezone_set(Config::get('APP_TIMEZONE', 'Asia/Jakarta'));

set_error_handler(static function (int $severity, string $message, string $file, int $line): bool {
    if (!(error_reporting() & $severity)) {
        return false;
    }
    throw new ErrorException($message, 0, $severity, $file, $line);
});
