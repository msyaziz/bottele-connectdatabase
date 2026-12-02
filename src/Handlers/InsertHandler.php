<?php
declare(strict_types=1);

final class InsertHandler
{
    public static function start(int $userId, int $chatId): void
    {
        $sid = Router::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'insert',
            'table' => null,
            'step' => 'pick_table',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        Telegram::send(
            $chatId,
            'Pilih tabel untuk menambah data:',
            Router::tableButtons($sid, true)
        );
    }

    public static function text(int $userId, int $chatId, array $state, string $text): void
    {
        if (($state['step'] ?? '') !== 'ask_field') {
            Telegram::send($chatId, 'Pilih tabel lewat tombol yang tersedia, atau kirim /insert untuk mengulang.');
            return;
        }

        $table = (string) ($state['table'] ?? '');
        $field = (string) ($state['field'] ?? '');
        $tables = Repository::tables();
        if (!isset($tables[$table]['fields'][$field])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /insert untuk mengulang.');
            return;
        }

        $fieldDef = $tables[$table]['fields'][$field];
        [$ok, $value, $err] = Validator::check($fieldDef, $text);
        if (!$ok) {
            self::sendFieldPrompt($chatId, (string) $state['sid'], $fieldDef, "❌ $err");
            return;
        }

        $prefix = null;
        if (($fieldDef['type'] ?? '') === 'ref') {
            $refTable = (string) $fieldDef['ref'];
            try {
                $refRow = Repository::find($refTable, (int) $value);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'insert', $table);
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Gagal memeriksa {$fieldDef['label']}\nAlasan: $msg");
                return;
            }
            if ($refRow === null) {
                self::sendFieldPrompt(
                    $chatId,
                    (string) $state['sid'],
                    $fieldDef,
                    "❌ {$fieldDef['label']} #$value tidak ditemukan."
                );
                return;
            }
            $refName = $refTable === 'pemasok'
                ? (string) ($refRow['nama_pemasok'] ?? '')
                : (string) ($refRow['judul'] ?? '');
            $refLabel = $tables[$refTable]['label'] ?? $refTable;
            $prefix = "$refLabel ditemukan: #$value $refName";
        }

        self::saveFieldAndAdvance($userId, $chatId, $state, $field, $value, $prefix);
    }

    public static function callback(int $userId, int $chatId, array $state, string $type, string $value): void
    {
        $step = (string) ($state['step'] ?? '');
        $tables = Repository::tables();

        if ($step === 'pick_table' && $type === 't') {
            if (!isset($tables[$value]) || !($tables[$value]['writable'] ?? false) || empty($tables[$value]['insert'])) {
                Telegram::send($chatId, 'Tabel tidak valid.');
                return;
            }
            $firstField = $tables[$value]['insert'][0];
            $state['table'] = $value;
            $state['step'] = 'ask_field';
            $state['field'] = $firstField;
            $state['data'] = [];
            StateStore::put($userId, $state);

            $label = $tables[$value]['label'];
            $fieldDef = $tables[$value]['fields'][$firstField];
            self::sendFieldPrompt($chatId, (string) $state['sid'], $fieldDef, "Tambah data $label");
            return;
        }

        if ($step === 'ask_field') {
            $table = (string) ($state['table'] ?? '');
            $field = (string) ($state['field'] ?? '');
            if (!isset($tables[$table]['fields'][$field])) {
                StateStore::clear($userId);
                Telegram::send($chatId, 'Sesi tidak valid. Kirim /insert untuk mengulang.');
                return;
            }
            $fieldDef = $tables[$table]['fields'][$field];

            if ($type === 's' && $value === 'skip' && !($fieldDef['required'] ?? true)) {
                self::saveFieldAndAdvance($userId, $chatId, $state, $field, null, null);
                return;
            }

            if ($type === 'v' && ($fieldDef['type'] ?? '') === 'enum') {
                [$ok, $val, $err] = Validator::check($fieldDef, $value);
                if (!$ok) {
                    self::sendFieldPrompt($chatId, (string) $state['sid'], $fieldDef, "❌ $err");
                    return;
                }
                self::saveFieldAndAdvance($userId, $chatId, $state, $field, $val, null);
                return;
            }
        }

        Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
    }

    private static function saveFieldAndAdvance(
        int $userId,
        int $chatId,
        array $state,
        string $field,
        mixed $value,
        ?string $prefix
    ): void {
        $tables = Repository::tables();
        $table = (string) $state['table'];
        $insertFields = $tables[$table]['insert'];
        $state['data'][$field] = $value;

        $idx = array_search($field, $insertFields, true);
        if ($idx !== false && isset($insertFields[$idx + 1])) {
            $nextField = $insertFields[$idx + 1];
            $state['field'] = $nextField;
            StateStore::put($userId, $state);
            self::sendFieldPrompt($chatId, (string) $state['sid'], $tables[$table]['fields'][$nextField], $prefix);
            return;
        }

        self::commitInsert($userId, $chatId, $table, $state['data']);
    }

    private static function commitInsert(int $userId, int $chatId, string $table, array $data): void
    {
        $tables = Repository::tables();
        $label = strtolower((string) ($tables[$table]['label'] ?? $table));
        $newId = null;

        try {
            if ($table === 'pengadaan') {
                $bookId = (int) $data['id_buku'];
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                if ($bookBefore === null) {
                    Repository::rollBack();
                    throw new RuntimeException('Buku tidak ditemukan saat menyimpan pengadaan');
                }
                $newId = Repository::insert($table, $data);
                $bookAfter = Repository::lockBookStock($bookId);
                Repository::commit();

                $stokBefore = (int) $bookBefore['stok_tersedia'];
                $stokAfter = (int) ($bookAfter['stok_tersedia'] ?? $stokBefore);
                $judul = (string) $bookBefore['judul'];

                Logger::activity([
                    'telegram_id' => $userId,
                    'nama' => Router::userName(),
                    'aksi' => 'insert',
                    'tabel' => $table,
                    'id' => $newId,
                    'hasil' => 'berhasil',
                    'sebelum' => null,
                    'sesudah' => $data,
                    'pesan' => null,
                ]);
                StateStore::clear($userId);

                Telegram::send($chatId, implode("\n", [
                    "✅ Berhasil menambah pengadaan #$newId",
                    "Buku: #$bookId $judul",
                    'Jumlah: ' . $data['jumlah'],
                    "Stok tersedia: $stokBefore → $stokAfter",
                ]));
                return;
            }

            $newId = Repository::insert($table, $data);
            $created = Repository::find($table, $newId);

            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'insert',
                'tabel' => $table,
                'id' => $newId,
                'hasil' => 'berhasil',
                'sebelum' => null,
                'sesudah' => $data,
                'pesan' => null,
            ]);
            StateStore::clear($userId);

            $body = $created !== null ? "\n\n" . Formatter::record($table, $created) : '';
            Telegram::send($chatId, "✅ Berhasil menambah $label #$newId$body");
        } catch (PDOException $e) {
            Repository::rollBack();
            $errMsg = Router::handleDbError($e, 'insert', $table);
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'insert',
                'tabel' => $table,
                'id' => $newId,
                'hasil' => 'gagal',
                'sebelum' => null,
                'sesudah' => $data,
                'pesan' => $errMsg,
            ]);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal menambah $label\nAlasan: $errMsg");
        } catch (Throwable $e) {
            Repository::rollBack();
            Logger::error($e->getMessage(), ['aksi' => 'insert', 'tabel' => $table]);
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'insert',
                'tabel' => $table,
                'id' => $newId,
                'hasil' => 'gagal',
                'sebelum' => null,
                'sesudah' => $data,
                'pesan' => 'Terjadi kesalahan sistem.',
            ]);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal menambah $label\nAlasan: Terjadi kesalahan sistem.");
        }
    }

    private static function sendFieldPrompt(int $chatId, string $sid, array $fieldDef, ?string $prefix): void
    {
        $label = (string) $fieldDef['label'];
        $required = (bool) ($fieldDef['required'] ?? true);
        $prompt = ($fieldDef['type'] ?? '') === 'enum'
            ? "Pilih $label:"
            : "Masukkan $label" . ($required ? ':' : ' (opsional):');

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
            $buttons[] = [['text' => 'Lewati', 'callback_data' => "s:{$sid}:skip"]];
        }

        Telegram::send($chatId, $text, $buttons);
    }
}
