<?php
declare(strict_types=1);

final class TriggerHandler
{
    private const TRIGGERS = [
        'tambah' => [
            'icon' => '📥',
            'title' => 'Trigger Tambah Stok',
            'name' => 'trg_pengadaan_tambah_stok',
            'event' => 'AFTER INSERT ON pengadaan',
            'desc' => 'Menambah stok_total dan stok_tersedia buku, lalu mencatat mutasi PENGADAAN.',
            'fields' => ['id_pemasok', 'id_buku', 'jumlah', 'harga_beli'],
        ],
        'ubah' => [
            'icon' => '✏️',
            'title' => 'Trigger Ubah Stok',
            'name' => 'trg_pengadaan_ubah_stok',
            'event' => 'AFTER UPDATE ON pengadaan',
            'desc' => 'Menyesuaikan stok_total, stok_tersedia, dan mutasi stok saat jumlah pengadaan diubah.',
            'fields' => ['id_pengadaan', 'jumlah'],
        ],
        'kurangi' => [
            'icon' => '🗑️',
            'title' => 'Trigger Kurangi Stok',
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

        Telegram::send($chatId, 'Pilih trigger pada tabel pengadaan yang ingin dijalankan:', [
            [['text' => 'Tambah Stok (Insert)', 'callback_data' => "g:{$sid}:tambah"]],
            [['text' => 'Ubah Stok (Update)', 'callback_data' => "g:{$sid}:ubah"]],
            [['text' => 'Kurangi Stok (Delete)', 'callback_data' => "g:{$sid}:kurangi"]],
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
                Telegram::send($chatId, self::buildCard('❌ Gagal memeriksa pemasok:', [
                    ['Alasan', $msg],
                ]));
                return;
            }
            if ($pemasok === null) {
                self::promptParam($chatId, 'tambah', $field, "❌ Pemasok #$val tidak ditemukan.");
                return;
            }
            $state['data']['pemasok_nama'] = (string) $pemasok['nama_pemasok'];
            $prefix = self::buildCard('✅ Pemasok ditemukan:', [
                ['ID', (string) $val],
                ['Nama', (string) $pemasok['nama_pemasok']],
            ]);
        } elseif ($field === 'id_buku') {
            try {
                $buku = Repository::find('buku', (int) $val);
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
                StateStore::clear($userId);
                Telegram::send($chatId, self::buildCard('❌ Gagal memeriksa buku:', [
                    ['Alasan', $msg],
                ]));
                return;
            }
            if ($buku === null) {
                self::promptParam($chatId, 'tambah', $field, "❌ Buku #$val tidak ditemukan.");
                return;
            }
            $state['data']['buku_judul'] = (string) $buku['judul'];
            $state['data']['stok_saat_ini'] = (int) $buku['stok_tersedia'];
            $state['data']['stok_total_saat_ini'] = (int) $buku['stok_total'];
            $prefix = self::buildCard('✅ Buku ditemukan:', [
                ['ID', (string) $val],
                ['Judul', (string) $buku['judul']],
                ['Stok tersedia', (string) $buku['stok_tersedia']],
                ['Stok total', (string) $buku['stok_total']],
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
        $jumlah = (int) $p['jumlah'];
        $stokAvail = (int) ($state['data']['stok_saat_ini'] ?? 0);
        $stokTotal = (int) ($state['data']['stok_total_saat_ini'] ?? 0);
        $stokAvailEst = $stokAvail + $jumlah;
        $stokTotalEst = $stokTotal + $jumlah;
        $delta = Formatter::delta($stokAvail, $stokAvailEst);
        $perkiraanTotal = Formatter::rupiah((float) $p['harga_beli'] * $jumlah);

        $summary = self::buildSections(
            "Konfirmasi Eksekusi Trigger:\n\nTrigger: " . self::TRIGGERS['tambah']['name'] . ' (' . self::TRIGGERS['tambah']['event'] . ')',
            [
                'Data yang Anda isi' => [
                    ['ID Pemasok', "#{$p['id_pemasok']} " . ($state['data']['pemasok_nama'] ?? '')],
                    ['ID Buku', "#{$p['id_buku']} " . ($state['data']['buku_judul'] ?? '')],
                    ['Jumlah', "$jumlah eks"],
                    ['Harga beli', Formatter::rupiah($p['harga_beli']) . " (total: $perkiraanTotal)"],
                ],
                'Tabel yang akan terpengaruh' => [
                    ['pengadaan', '1 baris pengadaan baru ditambahkan'],
                    ["buku (#{$p['id_buku']} " . ($state['data']['buku_judul'] ?? '') . ')', "stok_tersedia $stokAvail → $stokAvailEst ($delta), stok_total $stokTotal → $stokTotalEst ($delta)"],
                    ['mutasi_stok_buku', "1 baris mutasi baru dicatat (jenis: PENGADAAN, jumlah: $jumlah, stok: $stokAvail → $stokAvailEst)"],
                ],
            ],
            'Apakah Anda setuju untuk melanjutkan?'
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
                $mutasi = $pg !== null ? Repository::findMutasiByPengadaan((int) $id) : null;
            } catch (PDOException $e) {
                $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
                StateStore::clear($userId);
                Telegram::send($chatId, self::buildCard('❌ Gagal mengambil data pengadaan:', [
                    ['Alasan', $msg],
                ]));
                return;
            }

            if ($pg === null) {
                self::promptParam($chatId, 'ubah', 'id_pengadaan', "❌ Pengadaan #$id tidak ditemukan.");
                return;
            }

            $stokAvail = (int) ($buku['stok_tersedia'] ?? 0);
            $stokTotal = (int) ($buku['stok_total'] ?? 0);
            $state['id'] = (int) $id;
            $state['field'] = 'jumlah';
            $state['data']['old_pengadaan'] = $pg;
            $state['data']['stok_saat_ini'] = $stokAvail;
            $state['data']['stok_total_saat_ini'] = $stokTotal;
            $state['data']['mutasi_id'] = $mutasi !== null ? (int) $mutasi['id_mutasi'] : null;
            $state['data']['mutasi_stok_sebelum'] = $mutasi !== null ? (int) $mutasi['stok_sebelum'] : null;
            StateStore::put($userId, $state);

            $prefix = self::buildCard("✅ Pengadaan #$id ditemukan:", [
                ['Buku', "#{$pg['id_buku']} " . ($pg['judul_buku'] ?? '')],
                ['Jumlah saat ini', "{$pg['jumlah']} eks"],
                ['Stok tersedia', (string) $stokAvail],
                ['Stok total', (string) $stokTotal],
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
            $newJumlah = (int) $val;
            if ($newJumlah === $oldJumlah) {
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
            $state['data']['params']['jumlah'] = $newJumlah;
            StateStore::put($userId, $state);

            $selisih = $newJumlah - $oldJumlah;
            $stokAvail = (int) ($state['data']['stok_saat_ini'] ?? 0);
            $stokTotal = (int) ($state['data']['stok_total_saat_ini'] ?? 0);
            $stokAvailEst = $stokAvail + $selisih;
            $stokTotalEst = $stokTotal + $selisih;
            $jumlahDelta = Formatter::delta($oldJumlah, $newJumlah);
            $stokDelta = Formatter::delta($stokAvail, $stokAvailEst);

            $mutasiId = $state['data']['mutasi_id'] ?? null;
            $mutasiLabel = $mutasiId !== null ? "mutasi_stok_buku (#$mutasiId)" : 'mutasi_stok_buku';
            $mutasiDesc = 'jumlah & stok_sesudah diperbarui oleh trigger';
            if (isset($state['data']['mutasi_stok_sebelum']) && $state['data']['mutasi_stok_sebelum'] !== null) {
                $mutasiSesudahEst = (int) $state['data']['mutasi_stok_sebelum'] + $newJumlah;
                $mutasiDesc = "jumlah → $newJumlah eks, stok_sesudah → $mutasiSesudahEst";
            }

            $summary = self::buildSections(
                "Konfirmasi Eksekusi Trigger:\n\nTrigger: " . self::TRIGGERS['ubah']['name'] . ' (' . self::TRIGGERS['ubah']['event'] . ')',
                [
                    'Data yang Anda isi' => [
                        ['ID Pengadaan', "#{$state['id']}"],
                        ['Jumlah baru', "$newJumlah eks (sebelumnya $oldJumlah eks, selisih $jumlahDelta eks)"],
                    ],
                    'Tabel yang akan terpengaruh' => [
                        ['pengadaan', "baris #{$state['id']} diperbarui (jumlah $oldJumlah → $newJumlah)"],
                        ["buku (#{$old['id_buku']} " . ($old['judul_buku'] ?? '') . ')', "stok_tersedia $stokAvail → $stokAvailEst ($stokDelta), stok_total $stokTotal → $stokTotalEst ($stokDelta)"],
                        [$mutasiLabel, $mutasiDesc],
                    ],
                ],
                'Apakah Anda setuju untuk melanjutkan?'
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
            $mutasi = $pg !== null ? Repository::findMutasiByPengadaan((int) $id) : null;
        } catch (PDOException $e) {
            $msg = Router::handleDbError($e, 'trigger', 'pengadaan');
            StateStore::clear($userId);
            Telegram::send($chatId, self::buildCard('❌ Gagal mengambil data pengadaan:', [
                ['Alasan', $msg],
            ]));
            return;
        }

        if ($pg === null) {
            self::promptParam($chatId, 'kurangi', 'id_pengadaan', "❌ Pengadaan #$id tidak ditemukan.");
            return;
        }

        $stokAvail = (int) ($buku['stok_tersedia'] ?? 0);
        $stokTotal = (int) ($buku['stok_total'] ?? 0);
        $mutasiId = $mutasi !== null ? (int) $mutasi['id_mutasi'] : null;

        $state['id'] = (int) $id;
        $state['step'] = 'confirm_exec';
        $state['field'] = null;
        $state['data']['old_pengadaan'] = $pg;
        $state['data']['stok_saat_ini'] = $stokAvail;
        $state['data']['stok_total_saat_ini'] = $stokTotal;
        $state['data']['mutasi_id'] = $mutasiId;
        StateStore::put($userId, $state);

        $jumlah = (int) $pg['jumlah'];
        $stokAvailEst = $stokAvail - $jumlah;
        $stokTotalEst = $stokTotal - $jumlah;
        $stokDelta = Formatter::delta($stokAvail, $stokAvailEst);
        $mutasiLabel = $mutasiId !== null ? "mutasi_stok_buku (#$mutasiId)" : 'mutasi_stok_buku';

        $summary = self::buildSections(
            "Konfirmasi Eksekusi Trigger:\n\nTrigger: " . self::TRIGGERS['kurangi']['name'] . ' (' . self::TRIGGERS['kurangi']['event'] . ')',
            [
                'Data yang Anda isi' => [
                    ['ID Pengadaan', "#$id"],
                    ['Pemasok', "#{$pg['id_pemasok']} " . ($pg['nama_pemasok'] ?? '')],
                    ['Buku', "#{$pg['id_buku']} " . ($pg['judul_buku'] ?? '')],
                    ['Jumlah pengadaan', "$jumlah eks"],
                ],
                'Tabel yang akan terpengaruh' => [
                    ['pengadaan', "baris #$id dihapus"],
                    ["buku (#{$pg['id_buku']} " . ($pg['judul_buku'] ?? '') . ')', "stok_tersedia $stokAvail → $stokAvailEst ($stokDelta), stok_total $stokTotal → $stokTotalEst ($stokDelta)"],
                    [$mutasiLabel, 'baris mutasi pengadaan terkait ikut dihapus oleh trigger'],
                ],
            ],
            "⚠️ Data pengadaan #$id akan dihapus agar trigger berjalan.\nApakah Anda setuju untuk melanjutkan?"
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
        $operation = match ($mode) {
            'tambah' => 'INSERT',
            'ubah' => 'UPDATE',
            default => 'DELETE',
        };
        $txStart = null;
        $execStart = null;
        $executionMs = null;
        $transactionMs = null;

        $logPerf = static function (string $status) use ($operation, &$executionMs, &$transactionMs): void {
            Logger::triggerPerformance([
                'update_id' => Router::updateId(),
                'operation' => $operation,
                'status' => $status,
                'execution_time_ms' => $executionMs,
                'transaction_time_ms' => $transactionMs,
            ]);
        };

        try {
            if ($mode === 'tambah') {
                $bookId = (int) $params['id_buku'];
                $txStart = hrtime(true);
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                if ($bookBefore === null) {
                    Repository::rollBack();
                    $transactionMs = (hrtime(true) - $txStart) / 1_000_000;
                    $txStart = null;
                    throw new RuntimeException('Buku tidak ditemukan saat menjalankan trigger');
                }
                $execStart = hrtime(true);
                $newId = Repository::insert('pengadaan', $params);
                $executionMs = (hrtime(true) - $execStart) / 1_000_000;
                $pgAfter = Repository::find('pengadaan', $newId);
                $bookAfter = Repository::lockBookStock($bookId);
                $mutasi = Repository::findMutasiByPengadaan($newId);
                Repository::commit();
                $transactionMs = (hrtime(true) - $txStart) / 1_000_000;

                $logPerf('berhasil');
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
                $deltaAvail = Formatter::delta($sAvailBefore, $sAvailAfter);
                $deltaTotal = Formatter::delta($sTotalBefore, $sTotalAfter);

                $totalHarga = $pgAfter !== null && isset($pgAfter['total'])
                    ? Formatter::rupiah($pgAfter['total'])
                    : Formatter::rupiah((float) $params['harga_beli'] * (int) $params['jumlah']);

                $mutasiLabel = $mutasi !== null ? "mutasi_stok_buku (#{$mutasi['id_mutasi']})" : 'mutasi_stok_buku';
                $mutasiInfo = $mutasi !== null
                    ? "baris baru dicatat (jenis: {$mutasi['jenis']}, jumlah: {$mutasi['jumlah']}, stok: {$mutasi['stok_sebelum']} → {$mutasi['stok_sesudah']})"
                    : 'tercatat oleh trigger';

                Telegram::send($chatId, self::buildSections(
                    "✅ Feedback Trigger $triggerName:",
                    [
                        'Hasil perubahan per tabel' => [
                            ['pengadaan', "#$newId ditambahkan (pemasok #{$params['id_pemasok']}, jumlah {$params['jumlah']} eks, total $totalHarga)"],
                            ["buku (#$bookId {$bookBefore['judul']})", "stok_tersedia $sAvailBefore → $sAvailAfter ($deltaAvail), stok_total $sTotalBefore → $sTotalAfter ($deltaTotal)"],
                            [$mutasiLabel, $mutasiInfo],
                        ],
                    ]
                ));
                return;
            }

            if ($mode === 'ubah') {
                $id = (int) $state['id'];
                $newJumlah = (int) $params['jumlah'];
                $old = Repository::find('pengadaan', $id);
                if ($old === null) {
                    $logPerf('gagal');
                    StateStore::clear($userId);
                    Telegram::send($chatId, "❌ Data pengadaan #$id tidak ditemukan.");
                    return;
                }

                $bookId = (int) $old['id_buku'];
                $txStart = hrtime(true);
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                $execStart = hrtime(true);
                Repository::update('pengadaan', $id, 'jumlah', $newJumlah);
                $executionMs = (hrtime(true) - $execStart) / 1_000_000;
                $pgAfter = Repository::find('pengadaan', $id);
                $bookAfter = Repository::lockBookStock($bookId);
                $mutasi = Repository::findMutasiByPengadaan($id);
                Repository::commit();
                $transactionMs = (hrtime(true) - $txStart) / 1_000_000;

                $logPerf('berhasil');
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
                $deltaAvail = Formatter::delta($sAvailBefore, $sAvailAfter);
                $deltaTotal = Formatter::delta($sTotalBefore, $sTotalAfter);

                $totalInfo = '';
                if (isset($old['total'], $pgAfter['total'])) {
                    $totalInfo = ', total ' . Formatter::rupiah($old['total']) . ' → ' . Formatter::rupiah($pgAfter['total']);
                }

                $mutasiLabel = $mutasi !== null ? "mutasi_stok_buku (#{$mutasi['id_mutasi']})" : 'mutasi_stok_buku';
                $mutasiInfo = $mutasi !== null
                    ? "diperbarui (jumlah: {$mutasi['jumlah']}, stok_sebelum: {$mutasi['stok_sebelum']}, stok_sesudah: {$mutasi['stok_sesudah']})"
                    : 'diperbarui oleh trigger';

                Telegram::send($chatId, self::buildSections(
                    "✅ Feedback Trigger $triggerName:",
                    [
                        'Hasil perubahan per tabel' => [
                            ['pengadaan', "#$id diubah (jumlah $oldJumlah → $newJumlah (" . Formatter::delta($oldJumlah, $newJumlah) . " eks)$totalInfo)"],
                            ["buku (#$bookId " . ($old['judul_buku'] ?? '') . ')', "stok_tersedia $sAvailBefore → $sAvailAfter ($deltaAvail), stok_total $sTotalBefore → $sTotalAfter ($deltaTotal)"],
                            [$mutasiLabel, $mutasiInfo],
                        ],
                    ]
                ));
                return;
            }

            // mode === 'kurangi'
            $id = (int) $state['id'];
            $old = Repository::find('pengadaan', $id);
            if ($old === null) {
                $logPerf('gagal');
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Data pengadaan #$id tidak ditemukan.");
                return;
            }

            $bookId = (int) $old['id_buku'];
            $txStart = hrtime(true);
            Repository::beginTransaction();
            $bookBefore = Repository::lockBookStock($bookId);
            $mutasiBefore = Repository::findMutasiByPengadaan($id);
            $execStart = hrtime(true);
            Repository::delete('pengadaan', $id);
            $executionMs = (hrtime(true) - $execStart) / 1_000_000;
            $bookAfter = Repository::lockBookStock($bookId);
            Repository::commit();
            $transactionMs = (hrtime(true) - $txStart) / 1_000_000;

            $logPerf('berhasil');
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
            $deltaAvail = Formatter::delta($sAvailBefore, $sAvailAfter);
            $deltaTotal = Formatter::delta($sTotalBefore, $sTotalAfter);

            $mutasiLabel = $mutasiBefore !== null ? "mutasi_stok_buku (#{$mutasiBefore['id_mutasi']})" : 'mutasi_stok_buku';
            $mutasiInfo = $mutasiBefore !== null
                ? 'baris mutasi pengadaan ikut dihapus oleh trigger'
                : 'mutasi terkait ikut dihapus oleh trigger';

            Telegram::send($chatId, self::buildSections(
                "✅ Feedback Trigger $triggerName:",
                [
                    'Hasil perubahan per tabel' => [
                        ['pengadaan', "#$id dihapus (jumlah {$old['jumlah']} eks)"],
                        ["buku (#$bookId " . ($old['judul_buku'] ?? '') . ')', "stok_tersedia $sAvailBefore → $sAvailAfter ($deltaAvail), stok_total $sTotalBefore → $sTotalAfter ($deltaTotal)"],
                        [$mutasiLabel, $mutasiInfo],
                    ],
                ]
            ));
        } catch (PDOException $e) {
            if ($execStart !== null && $executionMs === null) {
                $executionMs = (hrtime(true) - $execStart) / 1_000_000;
            }
            Repository::rollBack();
            if ($txStart !== null && $transactionMs === null) {
                $transactionMs = (hrtime(true) - $txStart) / 1_000_000;
            }
            $logPerf(ErrorMapper::isExpectedUserError($e) ? 'ditolak' : 'gagal');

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
            Telegram::send($chatId, self::buildCard("❌ Trigger $triggerName gagal dijalankan.", [
                ['Alasan', $errMsg],
            ]));
        } catch (Throwable $e) {
            if ($execStart !== null && $executionMs === null) {
                $executionMs = (hrtime(true) - $execStart) / 1_000_000;
            }
            Repository::rollBack();
            if ($txStart !== null && $transactionMs === null) {
                $transactionMs = (hrtime(true) - $txStart) / 1_000_000;
            }
            $logPerf('gagal');

            Logger::error($e->getMessage(), ['aksi' => 'trigger', 'trigger' => $triggerName]);
            StateStore::clear($userId);
            Telegram::send($chatId, self::buildCard("❌ Trigger $triggerName gagal dijalankan.", [
                ['Alasan', 'Terjadi kesalahan sistem.'],
            ]));
        }
    }

    private static function promptParam(int $chatId, string $mode, string $field, ?string $prefix): void
    {
        $tables = Repository::tables();
        if ($field === 'id_pengadaan') {
            $actionWord = $mode === 'kurangi' ? 'akan dihapus' : 'akan diubah';
            $prompt = "Masukkan ID pengadaan yang $actionWord:";
        } else {
            $label = (string) ($tables['pengadaan']['fields'][$field]['label'] ?? $field);
            $prompt = $mode === 'ubah' ? "Masukkan $label baru:" : "Masukkan $label:";
        }

        $text = $prefix !== null && $prefix !== '' ? "$prefix\n\n$prompt" : $prompt;
        Telegram::send($chatId, $text);
    }

    private static function sendConfirmation(int $chatId, string $sid, string $text): void
    {
        Telegram::send($chatId, $text, [[
            ['text' => '✅ Setuju & Lanjutkan', 'callback_data' => "c:{$sid}:yes"],
            ['text' => '❌ Batal', 'callback_data' => "c:{$sid}:no"],
        ]]);
    }

    /**
     * @param list<array{0: string, 1: string}> $rows
     */
    private static function buildCard(string $title, array $rows, ?string $footer = null): string
    {
        $lines = [$title];

        if ($rows !== []) {
            $lines[] = '';
            foreach ($rows as [$label, $value]) {
                $lines[] = "• $label: $value";
            }
        }

        if ($footer !== null && $footer !== '') {
            $lines[] = '';
            $lines[] = $footer;
        }

        return implode("\n", $lines);
    }

    /**
     * @param array<string, list<array{0: string, 1: string}>> $sections
     */
    private static function buildSections(string $header, array $sections, ?string $footer = null): string
    {
        $blocks = [$header];

        foreach ($sections as $sectionTitle => $rows) {
            $lines = ["$sectionTitle:"];
            foreach ($rows as [$label, $value]) {
                $lines[] = "• $label: $value";
            }
            $blocks[] = implode("\n", $lines);
        }

        if ($footer !== null && $footer !== '') {
            $blocks[] = $footer;
        }

        return implode("\n\n", $blocks);
    }
}
