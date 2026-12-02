<?php
declare(strict_types=1);

final class UpdateHandler
{
    public static function start(int $userId, int $chatId): void
    {
        $sid = Router::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'update',
            'table' => null,
            'step' => 'pick_table',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        Telegram::send(
            $chatId,
            'Pilih tabel yang datanya akan diubah:',
            Router::tableButtons($sid, true)
        );
    }

    public static function text(int $userId, int $chatId, array $state, string $text): void
    {
        $step = (string) ($state['step'] ?? '');
        $table = (string) ($state['table'] ?? '');
        $tables = Repository::tables();
        if (!isset($tables[$table])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /update untuk mengulang.');
            return;
        }
        $tableLabel = strtolower((string) $tables[$table]['label']);

        if ($step === 'ask_id') {
            [$ok, $id, $err] = Validator::check(['label' => 'ID', 'type' => 'ref'], $text);
            if (!$ok) {
                Telegram::send($chatId, "❌ $err\nMasukkan ID $tableLabel yang akan diubah:");
                return;
            }

            try {
                $row = Repository::find($table, (int) $id);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'update', $table);
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Gagal mengambil data $tableLabel #$id\nAlasan: $msg");
                return;
            }

            if ($row === null) {
                Telegram::send($chatId, "❌ Data $tableLabel #$id tidak ditemukan. Masukkan ID lain:");
                return;
            }

            $state['id'] = (int) $id;
            $state['step'] = 'pick_field';
            StateStore::put($userId, $state);

            $buttons = self::fieldButtons((string) $state['sid'], $table);
            Telegram::send(
                $chatId,
                Formatter::record($table, $row) . "\n\nPilih kolom yang akan diubah:",
                $buttons
            );
            return;
        }

        if ($step === 'ask_value') {
            $field = (string) ($state['field'] ?? '');
            if (!isset($tables[$table]['fields'][$field])) {
                StateStore::clear($userId);
                Telegram::send($chatId, 'Sesi tidak valid. Kirim /update untuk mengulang.');
                return;
            }
            $fieldDef = $tables[$table]['fields'][$field];
            [$ok, $val, $err] = Validator::check($fieldDef, $text);
            if (!$ok) {
                self::sendValuePrompt($chatId, (string) $state['sid'], $fieldDef, "❌ $err");
                return;
            }

            if (($fieldDef['type'] ?? '') === 'ref') {
                $refTable = (string) $fieldDef['ref'];
                try {
                    $refRow = Repository::find($refTable, (int) $val);
                } catch (PDOException $e) {
                    $msg = Router::handleDbError($e, 'update', $table);
                    StateStore::clear($userId);
                    Telegram::send($chatId, "❌ Gagal memeriksa {$fieldDef['label']}\nAlasan: $msg");
                    return;
                }
                if ($refRow === null) {
                    self::sendValuePrompt(
                        $chatId,
                        (string) $state['sid'],
                        $fieldDef,
                        "❌ {$fieldDef['label']} #$val tidak ditemukan."
                    );
                    return;
                }
            }

            self::applyUpdate($userId, $chatId, $state, $field, $val);
            return;
        }

        Telegram::send($chatId, 'Pilih opsi lewat tombol yang tersedia, atau kirim /update untuk mengulang.');
    }

    public static function callback(int $userId, int $chatId, array $state, string $type, string $value): void
    {
        $step = (string) ($state['step'] ?? '');
        $tables = Repository::tables();

        if ($step === 'pick_table' && $type === 't') {
            if (!isset($tables[$value]) || !($tables[$value]['writable'] ?? false) || empty($tables[$value]['update'])) {
                Telegram::send($chatId, 'Tabel tidak valid.');
                return;
            }
            $state['table'] = $value;
            $state['step'] = 'ask_id';
            StateStore::put($userId, $state);

            $label = strtolower((string) $tables[$value]['label']);
            Telegram::send($chatId, "Masukkan ID $label yang akan diubah:");
            return;
        }

        $table = (string) ($state['table'] ?? '');
        if ($step === 'pick_field' && $type === 'f') {
            if (!isset($tables[$table]) || !in_array($value, $tables[$table]['update'], true)) {
                Telegram::send($chatId, 'Kolom tidak valid.');
                return;
            }
            $state['field'] = $value;
            $state['step'] = 'ask_value';
            StateStore::put($userId, $state);

            self::sendValuePrompt($chatId, (string) $state['sid'], $tables[$table]['fields'][$value], null);
            return;
        }

        if ($step === 'ask_value') {
            $field = (string) ($state['field'] ?? '');
            if (!isset($tables[$table]['fields'][$field])) {
                StateStore::clear($userId);
                Telegram::send($chatId, 'Sesi tidak valid. Kirim /update untuk mengulang.');
                return;
            }
            $fieldDef = $tables[$table]['fields'][$field];

            if ($type === 's' && $value === 'skip' && !($fieldDef['required'] ?? true)) {
                self::applyUpdate($userId, $chatId, $state, $field, null);
                return;
            }

            if ($type === 'v' && ($fieldDef['type'] ?? '') === 'enum') {
                [$ok, $val, $err] = Validator::check($fieldDef, $value);
                if (!$ok) {
                    self::sendValuePrompt($chatId, (string) $state['sid'], $fieldDef, "❌ $err");
                    return;
                }
                self::applyUpdate($userId, $chatId, $state, $field, $val);
                return;
            }
        }

        Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
    }

    private static function applyUpdate(int $userId, int $chatId, array $state, string $field, mixed $newVal): void
    {
        $tables = Repository::tables();
        $table = (string) $state['table'];
        $id = (int) $state['id'];
        $tableLabel = strtolower((string) $tables[$table]['label']);
        $fieldDef = $tables[$table]['fields'][$field];
        $fieldLabel = (string) $fieldDef['label'];

        try {
            $oldRow = Repository::find($table, $id);
            if ($oldRow === null) {
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Data $tableLabel #$id tidak ditemukan.");
                return;
            }

            $oldVal = $oldRow[$field] ?? null;
            if (self::isSameValue((string) $fieldDef['type'], $oldVal, $newVal)) {
                StateStore::clear($userId);
                Telegram::send($chatId, 'Tidak ada perubahan.');
                return;
            }

            $stokLine = null;
            if ($table === 'pengadaan') {
                $bookId = (int) $oldRow['id_buku'];
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                Repository::update($table, $id, $field, $newVal);
                $bookAfter = Repository::lockBookStock($bookId);
                Repository::commit();

                if ($bookBefore !== null && $bookAfter !== null) {
                    $stokLine = 'Stok tersedia: ' . $bookBefore['stok_tersedia'] . ' → ' . $bookAfter['stok_tersedia'];
                }
            } else {
                Repository::update($table, $id, $field, $newVal);
            }

            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'update',
                'tabel' => $table,
                'id' => $id,
                'hasil' => 'berhasil',
                'sebelum' => [$field => $oldVal],
                'sesudah' => [$field => $newVal],
                'pesan' => null,
            ]);
            StateStore::clear($userId);

            $lines = [
                "✅ Berhasil mengubah $tableLabel #$id",
                "$fieldLabel: " . Formatter::val($oldVal) . ' → ' . Formatter::val($newVal),
            ];
            if ($stokLine !== null) {
                $lines[] = $stokLine;
            }
            Telegram::send($chatId, implode("\n", $lines));
        } catch (PDOException $e) {
            Repository::rollBack();
            $errMsg = Router::handleDbError($e, 'update', $table);
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'update',
                'tabel' => $table,
                'id' => $id,
                'hasil' => 'gagal',
                'sebelum' => null,
                'sesudah' => [$field => $newVal],
                'pesan' => $errMsg,
            ]);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal mengubah $tableLabel #$id\nAlasan: $errMsg");
        } catch (Throwable $e) {
            Repository::rollBack();
            Logger::error($e->getMessage(), ['aksi' => 'update', 'tabel' => $table, 'id' => $id]);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal mengubah $tableLabel #$id\nAlasan: Terjadi kesalahan sistem.");
        }
    }

    private static function fieldButtons(string $sid, string $table): array
    {
        $tables = Repository::tables();
        $buttons = [];
        $row = [];
        foreach ($tables[$table]['update'] as $col) {
            $label = (string) ($tables[$table]['fields'][$col]['label'] ?? $col);
            $row[] = ['text' => $label, 'callback_data' => "f:{$sid}:{$col}"];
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

    private static function sendValuePrompt(int $chatId, string $sid, array $fieldDef, ?string $prefix): void
    {
        $label = (string) $fieldDef['label'];
        $required = (bool) ($fieldDef['required'] ?? true);
        $prompt = ($fieldDef['type'] ?? '') === 'enum'
            ? "Pilih $label baru:"
            : "Masukkan $label baru" . ($required ? ':' : ' (atau kosongkan):');
        $text = $prefix !== null && $prefix !== '' ? "$prefix\n\n$prompt" : $prompt;

        $buttons = [];
        if (($fieldDef['type'] ?? '') === 'enum') {
            $row = [];
            foreach ($fieldDef['options'] ?? [] as $opt) {
                $row[] = ['text' => (string) $opt, 'callback_data' => "v:{$sid}:{$opt}"];
            }
            if ($row !== []) {
                $buttons[] = $row;
            }
        }
        if (!$required) {
            $buttons[] = [['text' => 'Kosongkan', 'callback_data' => "s:{$sid}:skip"]];
        }

        Telegram::send($chatId, $text, $buttons);
    }

    private static function isSameValue(string $type, mixed $oldVal, mixed $newVal): bool
    {
        if ($oldVal === null && $newVal === null) {
            return true;
        }
        if ($oldVal === null || $newVal === null) {
            return false;
        }
        if ($type === 'int' || $type === 'ref') {
            return (int) $oldVal === (int) $newVal;
        }
        if ($type === 'decimal') {
            return self::normalizeDecimal((string) $oldVal) === self::normalizeDecimal((string) $newVal);
        }
        return (string) $oldVal === (string) $newVal;
    }

    private static function normalizeDecimal(string $value): string
    {
        $parts = explode('.', trim($value), 2);
        $intPart = ltrim($parts[0], '0');
        $intPart = $intPart === '' ? '0' : $intPart;
        $decPart = str_pad(substr($parts[1] ?? '', 0, 2), 2, '0');
        return $intPart . '.' . $decPart;
    }
}
