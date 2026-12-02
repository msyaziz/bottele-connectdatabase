<?php
declare(strict_types=1);

final class ReadHandler
{
    public static function start(int $userId, int $chatId): void
    {
        $sid = Router::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'read',
            'table' => null,
            'step' => 'pick_table',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        Telegram::send(
            $chatId,
            'Pilih tabel yang ingin dilihat:',
            Router::tableButtons($sid, false)
        );
    }

    public static function text(int $userId, int $chatId, array $state, string $text): void
    {
        $step = (string) ($state['step'] ?? '');
        $table = (string) ($state['table'] ?? '');
        $tables = Repository::tables();
        if (!isset($tables[$table])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /read untuk mengulang.');
            return;
        }
        $label = strtolower((string) $tables[$table]['label']);

        if ($step === 'ask_search_id') {
            [$ok, $id, $err] = Validator::check(['label' => 'ID', 'type' => 'ref'], $text);
            if (!$ok) {
                Telegram::send($chatId, "❌ $err\nMasukkan ID $label yang dicari:");
                return;
            }

            try {
                $row = Repository::find($table, (int) $id);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'read', $table);
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Gagal membaca data $label\nAlasan: $msg");
                return;
            }

            if ($row === null) {
                Telegram::send($chatId, "Data $label #$id tidak ditemukan.");
                return;
            }

            Telegram::send($chatId, Formatter::record($table, $row));
            return;
        }

        if ($step === 'ask_search_name') {
            [$ok, $query, $err] = Validator::check(['label' => 'Kata kunci', 'type' => 'string', 'max' => 150, 'required' => true], $text);
            if (!$ok) {
                Telegram::send($chatId, "❌ $err\nMasukkan kata kunci pencarian:");
                return;
            }

            $state['query'] = (string) $query;
            $state['step'] = 'browse';
            StateStore::put($userId, $state);

            self::renderPage($userId, $chatId, $state, 1);
            return;
        }

        Telegram::send($chatId, 'Pilih opsi lewat tombol yang tersedia, atau kirim /read untuk mengulang.');
    }

    public static function callback(int $userId, int $chatId, array $state, string $type, string $value): void
    {
        $step = (string) ($state['step'] ?? '');
        $sid = (string) ($state['sid'] ?? '');
        $tables = Repository::tables();

        if ($step === 'pick_table' && $type === 't') {
            if (!isset($tables[$value])) {
                Telegram::send($chatId, 'Tabel tidak valid.');
                return;
            }
            $state['table'] = $value;
            $state['step'] = 'pick_mode';
            StateStore::put($userId, $state);

            $label = $tables[$value]['label'];
            Telegram::send($chatId, "Tabel: $label\nPilih cara melihat data:", [
                [
                    ['text' => 'Lihat semua', 'callback_data' => "m:{$sid}:all"],
                    ['text' => 'Cari ID', 'callback_data' => "m:{$sid}:id"],
                ],
                [
                    ['text' => 'Cari nama/judul', 'callback_data' => "m:{$sid}:name"],
                ],
            ]);
            return;
        }

        $table = (string) ($state['table'] ?? '');
        if (!isset($tables[$table])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /read untuk mengulang.');
            return;
        }
        $label = strtolower((string) $tables[$table]['label']);

        if ($step === 'pick_mode' && $type === 'm') {
            if ($value === 'all') {
                $state['step'] = 'browse';
                $state['query'] = null;
                StateStore::put($userId, $state);
                self::renderPage($userId, $chatId, $state, 1);
                return;
            }
            if ($value === 'id') {
                $state['step'] = 'ask_search_id';
                StateStore::put($userId, $state);
                Telegram::send($chatId, "Masukkan ID $label yang dicari:");
                return;
            }
            if ($value === 'name') {
                $state['step'] = 'ask_search_name';
                StateStore::put($userId, $state);
                Telegram::send($chatId, self::searchPrompt($table));
                return;
            }
        }

        if ($step === 'browse' && $type === 'p') {
            $page = max(1, (int) $value);
            self::renderPage($userId, $chatId, $state, $page);
            return;
        }

        Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
    }

    private static function renderPage(int $userId, int $chatId, array $state, int $page): void
    {
        $table = (string) $state['table'];
        $sid = (string) $state['sid'];
        $query = isset($state['query']) ? (string) $state['query'] : null;
        $pageSize = max(1, (int) Config::get('PAGE_SIZE', '5'));

        try {
            $res = Repository::page($table, $page, $query);
        } catch (PDOException $e) {
            $msg = Router::handleDbError($e, 'read', $table);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal membaca data\nAlasan: $msg");
            return;
        }

        $rows = $res['rows'];
        $total = (int) $res['total'];
        $totalPages = max(1, (int) ceil($total / $pageSize));

        if ($total > 0 && $page > $totalPages) {
            $page = $totalPages;
            try {
                $res = Repository::page($table, $page, $query);
                $rows = $res['rows'];
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'read', $table);
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Gagal membaca data\nAlasan: $msg");
                return;
            }
        }

        $text = Formatter::page($table, $rows, $page, $total, $pageSize, $query);
        $navRow = [];
        if ($page > 1) {
            $navRow[] = ['text' => '⬅️ Sebelumnya', 'callback_data' => "p:{$sid}:" . ($page - 1)];
        }
        if ($page < $totalPages) {
            $navRow[] = ['text' => 'Berikutnya ➡️', 'callback_data' => "p:{$sid}:" . ($page + 1)];
        }
        $buttons = $navRow !== [] ? [$navRow] : [];

        Telegram::send($chatId, $text, $buttons);
    }

    private static function searchPrompt(string $table): string
    {
        return match ($table) {
            'anggota' => 'Masukkan nama anggota yang dicari:',
            'buku' => 'Masukkan judul buku yang dicari:',
            'pemasok' => 'Masukkan nama pemasok yang dicari:',
            'pengadaan' => 'Masukkan judul buku atau nama pemasok yang dicari:',
            'peminjaman' => 'Masukkan nama anggota atau judul buku yang dicari:',
            'mutasi_stok_buku' => 'Masukkan judul buku yang dicari:',
            default => 'Masukkan kata kunci yang dicari:',
        };
    }
}
