<?php
declare(strict_types=1);

final class TriggerHandler
{
    private const DIVIDER = '━━━━━━━━━━━━━━━━━━━━━━';

    private const TRIGGERS = [
        'tambah' => [
            'icon' => '📥',
            'title' => 'TRIGGER TAMBAH STOK',
            'name' => 'trg_pengadaan_tambah_stok',
            'event' => 'AFTER INSERT ON pengadaan',
            'desc' => 'Menambah stok_total dan stok_tersedia buku, lalu mencatat mutasi PENGADAAN.',
            'fields' => ['id_pemasok', 'id_buku', 'jumlah', 'harga_beli'],
        ],
        'ubah' => [
            'icon' => '✏️',
            'title' => 'TRIGGER UBAH STOK',
            'name' => 'trg_pengadaan_ubah_stok',
            'event' => 'AFTER UPDATE ON pengadaan',
            'desc' => 'Menyesuaikan stok_total, stok_tersedia, dan mutasi stok saat jumlah pengadaan diubah.',
            'fields' => ['id_pengadaan', 'jumlah'],
        ],
        'kurangi' => [
            'icon' => '🗑️',
            'title' => 'TRIGGER KURANGI STOK',
            'name' => 'trg_pengadaan_kurangi_stok',
            'event' => 'BEFORE DELETE ON pengadaan',
            'desc' => 'Mengurangi stok_total dan stok_tersedia buku serta menghapus mutasi pengadaan.',
            'fields' => ['id_pengadaan'],
        ],
    ];

    public static function start(int $userId, int $chatId): void
    {
        $sid = Router::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'trigger',
            'table' => 'pengadaan',
            'step' => 'pick_trigger',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        $msg = self::buildCard(
            '⚡ MENU TRIGGER DATABASE',
            [],
            'Pilih trigger pada tabel pengadaan yang ingin dijalankan:'
        );

        Telegram::send($chatId, $msg, [
            [['text' => '📥 Tambah Stok · AFTER INSERT', 'callback_data' => "g:{$sid}:tambah"]],
            [['text' => '✏️ Ubah Stok · AFTER UPDATE', 'callback_data' => "g:{$sid}:ubah"]],
            [['text' => '🗑️ Kurangi Stok · BEFORE DELETE', 'callback_data' => "g:{$sid}:kurangi"]],
        ]);
    }

    public static function text(int $userId, int $chatId, array $state, string $text): void
    {
        if (($state['step'] ?? '') !== 'ask_param') {
            Telegram::send($chatId, 'Pilih opsi lewat tombol yang tersedia, atau kirim /trigger untuk mengulang.');
            return;
        }

        $mode = (string) ($state['data']['trigger'] ?? '');
        $field = (string) ($state['field'] ?? '');
        if (!isset(self::TRIGGERS[$mode])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /trigger untuk mengulang.');
            return;
        }

        if ($mode === 'tambah') {
            self::handleTambahInput($userId, $chatId, $state, $field, $text);
            return;
        }

        if ($mode === 'ubah') {
            self::handleUbahInput($userId, $chatId, $state, $field, $text);
            return;
        }

        self::handleKurangiInput($userId, $chatId, $state, $text);
    }

    public static function callback(int $userId, int $chatId, array $state, string $type, string $value): void
    {
        $step = (string) ($state['step'] ?? '');

        if ($step === 'pick_trigger' && $type === 'g') {
            if (!isset(self::TRIGGERS[$value])) {
                Telegram::send($chatId, 'Pilihan trigger tidak valid.');
                return;
            }
            $def = self::TRIGGERS[$value];
            $firstField = $def['fields'][0];

            $state['step'] = 'ask_param';
            $state['field'] = $firstField;
            $state['id'] = null;
            $state['data'] = [
                'trigger' => $value,
                'params' => [],
            ];
            StateStore::put($userId, $state);

            $intro = self::buildCard("{$def['icon']} {$def['title']}", [
                ['Nama', $def['name']],
                ['Event', $def['event']],
                ['Efek', $def['desc']],
            ]);
            self::promptParam($chatId, $value, $firstField, $intro);
            return;
        }

        if ($step === 'confirm_exec' && $type === 'c') {
            if ($value === 'no') {
                StateStore::clear($userId);
                Telegram::send($chatId, '❌ Eksekusi trigger dibatalkan.');
                return;
            }
            if ($value === 'yes') {
                self::executeTrigger($userId, $chatId, $state);
                return;
            }
        }

        Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
    }

    private static function handleTambahInput(int $userId, int $chatId, array $state, string $field, string $text): void
    {
        $tables = Repository::tables();
        if (!isset($tables['pengadaan']['fields'][$field])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /trigger untuk mengulang.');
            return;
        }

        $fieldDef = $tables['pengadaan']['fields'][$field];
        [$ok, $val, $err] = Validator::check($fieldDef, $text);
        if (!$ok) {
            self::promptParam($chatId, 'tambah', $field, "❌ $err");
            return;
        }

        $prefix = null;
        if ($field === 'id_pemasok') {
            try {
                $pemasok = Repository::find('pemasok', (int) $val);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
                StateStore::clear($userId);
                Telegram::send($chatId, self::buildCard('❌ GAGAL MEMERIKSA PEMASOK', [
                    ['Alasan', $msg],
                ]));
                return;
            }
            if ($pemasok === null) {
                self::promptParam($chatId, 'tambah', $field, "❌ Pemasok ID $val tidak ditemukan.");
                return;
            }
            $state['data']['pemasok_nama'] = (string) $pemasok['nama_pemasok'];
            $prefix = self::buildCard('✅ PEMASOK DITEMUKAN', [
                ['ID', (string) $val],
                ['Nama', (string) $pemasok['nama_pemasok']],
            ]);
        } elseif ($field === 'id_buku') {
            try {
                $buku = Repository::find('buku', (int) $val);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
                StateStore::clear($userId);
                Telegram::send($chatId, self::buildCard('❌ GAGAL MEMERIKSA BUKU', [
                    ['Alasan', $msg],
                ]));
                return;
            }
            if ($buku === null) {
                self::promptParam($chatId, 'tambah', $field, "❌ Buku ID $val tidak ditemukan.");
                return;
            }
            $state['data']['buku_judul'] = (string) $buku['judul'];
            $state['data']['stok_saat_ini'] = (int) $buku['stok_tersedia'];
            $prefix = self::buildCard('✅ BUKU DITEMUKAN', [
                ['ID', (string) $val],
                ['Judul', (string) $buku['judul']],
                ['Stok', "{$buku['stok_tersedia']} tersedia"],
            ]);
        }

        $state['data']['params'][$field] = $val;
        $fields = self::TRIGGERS['tambah']['fields'];
        $idx = array_search($field, $fields, true);
        if ($idx !== false && isset($fields[$idx + 1])) {
            $nextField = $fields[$idx + 1];
            $state['field'] = $nextField;
            StateStore::put($userId, $state);
            self::promptParam($chatId, 'tambah', $nextField, $prefix);
            return;
        }

        $state['step'] = 'confirm_exec';
        $state['field'] = null;
        StateStore::put($userId, $state);

        $p = $state['data']['params'];
        $stokSekarang = (int) ($state['data']['stok_saat_ini'] ?? 0);
        $stokPerkiraan = $stokSekarang + (int) $p['jumlah'];
        $delta = Formatter::delta($stokSekarang, $stokPerkiraan);

        $summary = self::buildCard(
            '⚡ KONFIRMASI EKSEKUSI TRIGGER',
            [
                ['Trigger', self::TRIGGERS['tambah']['name']],
                ['Event', self::TRIGGERS['tambah']['event']],
                ['Pemasok', "#{$p['id_pemasok']} " . ($state['data']['pemasok_nama'] ?? '')],
                ['Buku', "#{$p['id_buku']} " . ($state['data']['buku_judul'] ?? '')],
                ['Jumlah', "{$p['jumlah']} eks"],
                ['Harga beli', Formatter::rupiah($p['harga_beli'])],
                ['Perkiraan', "Stok $stokSekarang → $stokPerkiraan ($delta)"],
            ],
            'Jalankan trigger sekarang?'
        );

        self::sendConfirmation($chatId, (string) $state['sid'], $summary);
    }

    private static function handleUbahInput(int $userId, int $chatId, array $state, string $field, string $text): void
    {
        if ($field === 'id_pengadaan') {
            [$ok, $id, $err] = Validator::check(['label' => 'ID pengadaan', 'type' => 'ref'], $text);
            if (!$ok) {
                self::promptParam($chatId, 'ubah', 'id_pengadaan', "❌ $err");
                return;
            }

            try {
                $pg = Repository::find('pengadaan', (int) $id);
                $buku = $pg !== null ? Repository::find('buku', (int) $pg['id_buku']) : null;
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
                StateStore::clear($userId);
                Telegram::send($chatId, self::buildCard('❌ GAGAL MENGAMBIL DATA PENGADAAN', [
                    ['Alasan', $msg],
                ]));
                return;
            }

            if ($pg === null) {
                self::promptParam($chatId, 'ubah', 'id_pengadaan', "❌ Pengadaan ID $id tidak ditemukan.");
                return;
            }

            $stokSekarang = (int) ($buku['stok_tersedia'] ?? 0);
            $state['id'] = (int) $id;
            $state['field'] = 'jumlah';
            $state['data']['old_pengadaan'] = $pg;
            $state['data']['stok_saat_ini'] = $stokSekarang;
            StateStore::put($userId, $state);

            $prefix = self::buildCard("✅ PENGADAAN #$id DITEMUKAN", [
                ['Buku', "#{$pg['id_buku']} " . ($pg['judul_buku'] ?? '')],
                ['Jumlah saat ini', "{$pg['jumlah']} eks"],
                ['Stok tersedia', (string) $stokSekarang],
            ]);
            self::promptParam($chatId, 'ubah', 'jumlah', $prefix);
            return;
        }

        if ($field === 'jumlah') {
            $tables = Repository::tables();
            [$ok, $val, $err] = Validator::check($tables['pengadaan']['fields']['jumlah'], $text);
            if (!$ok) {
                self::promptParam($chatId, 'ubah', 'jumlah', "❌ $err");
                return;
            }

            $old = $state['data']['old_pengadaan'] ?? [];
            $oldJumlah = (int) ($old['jumlah'] ?? 0);
            if ((int) $val === $oldJumlah) {
                self::promptParam(
                    $chatId,
                    'ubah',
                    'jumlah',
                    "❌ Jumlah baru ($val) sama dengan jumlah saat ini. Trigger trg_pengadaan_ubah_stok hanya mengubah stok jika jumlah berbeda."
                );
                return;
            }

            $state['step'] = 'confirm_exec';
            $state['field'] = null;
            $state['data']['params']['jumlah'] = (int) $val;
            StateStore::put($userId, $state);

            $stokSekarang = (int) ($state['data']['stok_saat_ini'] ?? 0);
            $stokPerkiraan = $stokSekarang + ((int) $val - $oldJumlah);
            $jumlahDelta = Formatter::delta($oldJumlah, (int) $val);
            $stokDelta = Formatter::delta($stokSekarang, $stokPerkiraan);

            $summary = self::buildCard(
                '⚡ KONFIRMASI EKSEKUSI TRIGGER',
                [
                    ['Trigger', self::TRIGGERS['ubah']['name']],
                    ['Event', self::TRIGGERS['ubah']['event']],
                    ['Pengadaan', "ID {$state['id']}"],
                    ['Buku', "#{$old['id_buku']} " . ($old['judul_buku'] ?? '')],
                    ['Jumlah', "$oldJumlah → $val ($jumlahDelta eks)"],
                    ['Perkiraan', "Stok $stokSekarang → $stokPerkiraan ($stokDelta)"],
                ],
                'Jalankan trigger sekarang?'
            );

            self::sendConfirmation($chatId, (string) $state['sid'], $summary);
        }
    }

    private static function handleKurangiInput(int $userId, int $chatId, array $state, string $text): void
    {
        [$ok, $id, $err] = Validator::check(['label' => 'ID pengadaan', 'type' => 'ref'], $text);
        if (!$ok) {
            self::promptParam($chatId, 'kurangi', 'id_pengadaan', "❌ $err");
            return;
        }

        try {
            $pg = Repository::find('pengadaan', (int) $id);
            $buku = $pg !== null ? Repository::find('buku', (int) $pg['id_buku']) : null;
        } catch (PDOException $e) {
            $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
            StateStore::clear($userId);
            Telegram::send($chatId, self::buildCard('❌ GAGAL MENGAMBIL DATA PENGADAAN', [
                ['Alasan', $msg],
            ]));
            return;
        }

        if ($pg === null) {
            self::promptParam($chatId, 'kurangi', 'id_pengadaan', "❌ Pengadaan ID $id tidak ditemukan.");
            return;
        }

        $stokSekarang = (int) ($buku['stok_tersedia'] ?? 0);
        $state['id'] = (int) $id;
        $state['step'] = 'confirm_exec';
        $state['field'] = null;
        $state['data']['old_pengadaan'] = $pg;
        $state['data']['stok_saat_ini'] = $stokSekarang;
        StateStore::put($userId, $state);

        $stokPerkiraan = $stokSekarang - (int) $pg['jumlah'];
        $stokDelta = Formatter::delta($stokSekarang, $stokPerkiraan);

        $summary = self::buildCard(
            '⚡ KONFIRMASI EKSEKUSI TRIGGER',
            [
                ['Trigger', self::TRIGGERS['kurangi']['name']],
                ['Event', self::TRIGGERS['kurangi']['event']],
                ['Pengadaan', "ID $id"],
                ['Pemasok', "#{$pg['id_pemasok']} " . ($pg['nama_pemasok'] ?? '')],
                ['Buku', "#{$pg['id_buku']} " . ($pg['judul_buku'] ?? '')],
                ['Jumlah', "{$pg['jumlah']} eks"],
                ['Perkiraan', "Stok $stokSekarang → $stokPerkiraan ($stokDelta)"],
            ],
            "⚠️ Data pengadaan ID $id akan dihapus agar trigger berjalan.\nJalankan trigger sekarang?"
        );

        self::sendConfirmation($chatId, (string) $state['sid'], $summary);
    }

    private static function executeTrigger(int $userId, int $chatId, array $state): void
    {
        $mode = (string) ($state['data']['trigger'] ?? '');
        if (!isset(self::TRIGGERS[$mode])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /trigger untuk mengulang.');
            return;
        }

        $triggerName = self::TRIGGERS[$mode]['name'];
        $params = $state['data']['params'] ?? [];
        $recordId = $state['id'] !== null ? (int) $state['id'] : null;

        try {
            if ($mode === 'tambah') {
                $bookId = (int) $params['id_buku'];
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                if ($bookBefore === null) {
                    Repository::rollBack();
                    throw new RuntimeException('Buku tidak ditemukan saat menjalankan trigger');
                }
                $newId = Repository::insert('pengadaan', $params);
                $bookAfter = Repository::lockBookStock($bookId);
                $mutasi = Repository::findMutasiByPengadaan($newId);
                Repository::commit();

                Logger::activity([
                    'telegram_id' => $userId,
                    'nama' => Router::userName(),
                    'aksi' => 'insert',
                    'tabel' => 'pengadaan',
                    'id' => $newId,
                    'hasil' => 'berhasil',
                    'sebelum' => null,
                    'sesudah' => $params,
                    'pesan' => "via /trigger: $triggerName",
                ]);
                StateStore::clear($userId);

                $sAvailBefore = (int) $bookBefore['stok_tersedia'];
                $sAvailAfter = (int) ($bookAfter['stok_tersedia'] ?? $sAvailBefore);
                $sTotalBefore = (int) $bookBefore['stok_total'];
                $sTotalAfter = (int) ($bookAfter['stok_total'] ?? $sTotalBefore);

                $mutasiInfo = $mutasi !== null
                    ? "ID {$mutasi['id_mutasi']} ({$mutasi['jenis']})"
                    : 'Tercatat oleh trigger';

                Telegram::send($chatId, self::buildCard('✅ TRIGGER BERHASIL DIJALANKAN', [
                    ['Trigger', $triggerName],
                    ['Aksi', "INSERT pengadaan (ID $newId)"],
                    ['Pemasok', "#{$params['id_pemasok']} " . ($state['data']['pemasok_nama'] ?? '')],
                    ['Buku', "#$bookId {$bookBefore['judul']}"],
                    ['Jumlah masuk', "{$params['jumlah']} eks (" . Formatter::rupiah($params['harga_beli']) . ')'],
                    ['Stok tersedia', "$sAvailBefore → $sAvailAfter (" . Formatter::delta($sAvailBefore, $sAvailAfter) . ')'],
                    ['Stok total', "$sTotalBefore → $sTotalAfter (" . Formatter::delta($sTotalBefore, $sTotalAfter) . ')'],
                    ['Mutasi stok', $mutasiInfo],
                ]));
                return;
            }

            if ($mode === 'ubah') {
                $id = (int) $state['id'];
                $newJumlah = (int) $params['jumlah'];
                $old = Repository::find('pengadaan', $id);
                if ($old === null) {
                    StateStore::clear($userId);
                    Telegram::send($chatId, "❌ Data pengadaan ID $id tidak ditemukan.");
                    return;
                }

                $bookId = (int) $old['id_buku'];
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                Repository::update('pengadaan', $id, 'jumlah', $newJumlah);
                $bookAfter = Repository::lockBookStock($bookId);
                $mutasi = Repository::findMutasiByPengadaan($id);
                Repository::commit();

                Logger::activity([
                    'telegram_id' => $userId,
                    'nama' => Router::userName(),
                    'aksi' => 'update',
                    'tabel' => 'pengadaan',
                    'id' => $id,
                    'hasil' => 'berhasil',
                    'sebelum' => ['jumlah' => (int) $old['jumlah']],
                    'sesudah' => ['jumlah' => $newJumlah],
                    'pesan' => "via /trigger: $triggerName",
                ]);
                StateStore::clear($userId);

                $oldJumlah = (int) $old['jumlah'];
                $sAvailBefore = (int) $bookBefore['stok_tersedia'];
                $sAvailAfter = (int) ($bookAfter['stok_tersedia'] ?? $sAvailBefore);
                $sTotalBefore = (int) $bookBefore['stok_total'];
                $sTotalAfter = (int) ($bookAfter['stok_total'] ?? $sTotalBefore);

                $mutasiInfo = $mutasi !== null
                    ? "ID {$mutasi['id_mutasi']} diperbarui (jumlah: {$mutasi['jumlah']}, stok sesudah: {$mutasi['stok_sesudah']})"
                    : 'Diperbarui oleh trigger';

                Telegram::send($chatId, self::buildCard('✅ TRIGGER BERHASIL DIJALANKAN', [
                    ['Trigger', $triggerName],
                    ['Aksi', "UPDATE pengadaan (ID $id)"],
                    ['Buku', "#$bookId " . ($old['judul_buku'] ?? '')],
                    ['Jumlah', "$oldJumlah → $newJumlah (" . Formatter::delta($oldJumlah, $newJumlah) . ' eks)'],
                    ['Stok tersedia', "$sAvailBefore → $sAvailAfter (" . Formatter::delta($sAvailBefore, $sAvailAfter) . ')'],
                    ['Stok total', "$sTotalBefore → $sTotalAfter (" . Formatter::delta($sTotalBefore, $sTotalAfter) . ')'],
                    ['Mutasi stok', $mutasiInfo],
                ]));
                return;
            }

            // mode === 'kurangi'
            $id = (int) $state['id'];
            $old = Repository::find('pengadaan', $id);
            if ($old === null) {
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Data pengadaan ID $id tidak ditemukan.");
                return;
            }

            $bookId = (int) $old['id_buku'];
            Repository::beginTransaction();
            $bookBefore = Repository::lockBookStock($bookId);
            $mutasiBefore = Repository::findMutasiByPengadaan($id);
            Repository::delete('pengadaan', $id);
            $bookAfter = Repository::lockBookStock($bookId);
            Repository::commit();

            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'delete',
                'tabel' => 'pengadaan',
                'id' => $id,
                'hasil' => 'berhasil',
                'sebelum' => $old,
                'sesudah' => null,
                'pesan' => "via /trigger: $triggerName",
            ]);
            StateStore::clear($userId);

            $sAvailBefore = (int) $bookBefore['stok_tersedia'];
            $sAvailAfter = (int) ($bookAfter['stok_tersedia'] ?? $sAvailBefore);
            $sTotalBefore = (int) $bookBefore['stok_total'];
            $sTotalAfter = (int) ($bookAfter['stok_total'] ?? $sTotalBefore);

            $mutasiInfo = $mutasiBefore !== null
                ? "ID {$mutasiBefore['id_mutasi']} ikut terhapus oleh trigger"
                : 'Mutasi terkait ikut terhapus oleh trigger';

            Telegram::send($chatId, self::buildCard('✅ TRIGGER BERHASIL DIJALANKAN', [
                ['Trigger', $triggerName],
                ['Aksi', "DELETE pengadaan (ID $id)"],
                ['Buku', "#$bookId " . ($old['judul_buku'] ?? '')],
                ['Jumlah dikurangi', "{$old['jumlah']} eks"],
                ['Stok tersedia', "$sAvailBefore → $sAvailAfter (" . Formatter::delta($sAvailBefore, $sAvailAfter) . ')'],
                ['Stok total', "$sTotalBefore → $sTotalAfter (" . Formatter::delta($sTotalBefore, $sTotalAfter) . ')'],
                ['Mutasi stok', $mutasiInfo],
            ]));
        } catch (PDOException $e) {
            Repository::rollBack();
            $errMsg = Router::handleDbError($e, 'trigger', 'pengadaan');
            $aksiLog = match ($mode) {
                'tambah' => 'insert',
                'ubah' => 'update',
                default => 'delete',
            };
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => $aksiLog,
                'tabel' => 'pengadaan',
                'id' => $recordId,
                'hasil' => 'gagal',
                'sebelum' => null,
                'sesudah' => $params !== [] ? $params : null,
                'pesan' => "via /trigger ($triggerName): $errMsg",
            ]);
            StateStore::clear($userId);
            Telegram::send($chatId, self::buildCard('❌ TRIGGER GAGAL DIJALANKAN', [
                ['Trigger', $triggerName],
                ['Alasan', $errMsg],
            ]));
        } catch (Throwable $e) {
            Repository::rollBack();
            Logger::error($e->getMessage(), ['aksi' => 'trigger', 'trigger' => $triggerName]);
            StateStore::clear($userId);
            Telegram::send($chatId, self::buildCard('❌ TRIGGER GAGAL DIJALANKAN', [
                ['Trigger', $triggerName],
                ['Alasan', 'Terjadi kesalahan sistem.'],
            ]));
        }
    }

    private static function promptParam(int $chatId, string $mode, string $field, ?string $prefix): void
    {
        $tables = Repository::tables();
        if ($field === 'id_pengadaan') {
            $actionWord = $mode === 'kurangi' ? 'akan dihapus' : 'akan diubah';
            $prompt = "✏️ Masukkan ID pengadaan yang $actionWord:";
        } else {
            $label = (string) ($tables['pengadaan']['fields'][$field]['label'] ?? $field);
            $prompt = $mode === 'ubah' ? "✏️ Masukkan $label baru:" : "✏️ Masukkan $label:";
        }

        $text = $prefix !== null && $prefix !== '' ? "$prefix\n\n$prompt" : $prompt;
        Telegram::send($chatId, $text);
    }

    private static function sendConfirmation(int $chatId, string $sid, string $text): void
    {
        Telegram::send($chatId, $text, [[
            ['text' => '✅ Jalankan Trigger', 'callback_data' => "c:{$sid}:yes"],
            ['text' => '❌ Batal', 'callback_data' => "c:{$sid}:no"],
        ]]);
    }

    /**
     * @param list<array{0: string, 1: string}> $rows
     */
    private static function buildCard(string $title, array $rows, ?string $footer = null): string
    {
        $lines = [$title, self::DIVIDER];

        $maxLen = 0;
        foreach ($rows as [$label, $_]) {
            $len = mb_strlen($label, 'UTF-8');
            if ($len > $maxLen) {
                $maxLen = $len;
            }
        }

        $count = count($rows);
        foreach ($rows as $i => [$label, $value]) {
            $branch = ($i === $count - 1) ? '└' : '├';
            $pad = str_repeat(' ', $maxLen - mb_strlen($label, 'UTF-8'));
            $lines[] = "$branch $label$pad : $value";
        }

        if ($footer !== null && $footer !== '') {
            if ($rows !== []) {
                $lines[] = '';
            }
            $lines[] = $footer;
        }

        return implode("\n", $lines);
    }
}
