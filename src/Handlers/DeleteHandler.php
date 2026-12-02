<?php
declare(strict_types=1);

final class DeleteHandler
{
    public static function start(int $userId, int $chatId): void
    {
        $sid = Router::newSid();
        StateStore::put($userId, [
            'sid' => $sid,
            'action' => 'delete',
            'table' => null,
            'step' => 'pick_table',
            'field' => null,
            'id' => null,
            'data' => [],
            'query' => null,
        ]);

        Telegram::send(
            $chatId,
            'Pilih tabel yang datanya akan dihapus:',
            Router::tableButtons($sid, true)
        );
    }

    public static function text(int $userId, int $chatId, array $state, string $text): void
    {
        if (($state['step'] ?? '') !== 'ask_id') {
            Telegram::send($chatId, 'Pilih tabel lewat tombol yang tersedia, atau kirim /delete untuk mengulang.');
            return;
        }

        $table = (string) ($state['table'] ?? '');
        $tables = Repository::tables();
        if (!isset($tables[$table])) {
            StateStore::clear($userId);
            Telegram::send($chatId, 'Sesi tidak valid. Kirim /delete untuk mengulang.');
            return;
        }
        $label = strtolower((string) $tables[$table]['label']);

        [$ok, $id, $err] = Validator::check(['label' => 'ID', 'type' => 'ref'], $text);
        if (!$ok) {
            Telegram::send($chatId, "❌ $err\nMasukkan ID $label yang akan dihapus:");
            return;
        }

        $idInt = (int) $id;
        $row = null;

        try {
            $row = Repository::find($table, $idInt);
            if ($row === null) {
                Logger::activity([
                    'telegram_id' => $userId,
                    'nama' => Router::userName(),
                    'aksi' => 'delete',
                    'tabel' => $table,
                    'id' => $idInt,
                    'hasil' => 'gagal',
                    'sebelum' => null,
                    'sesudah' => null,
                    'pesan' => 'Data tidak ditemukan.',
                ]);
                StateStore::clear($userId);
                Telegram::send($chatId, "❌ Gagal menghapus $label #$idInt\nAlasan: data tidak ditemukan.");
                return;
            }

            $stokLine = null;
            if ($table === 'pengadaan') {
                $bookId = (int) $row['id_buku'];
                Repository::beginTransaction();
                $bookBefore = Repository::lockBookStock($bookId);
                Repository::delete($table, $idInt);
                $bookAfter = Repository::lockBookStock($bookId);
                Repository::commit();

                if ($bookBefore !== null && $bookAfter !== null) {
                    $stokLine = "\nStok tersedia: " . $bookBefore['stok_tersedia'] . ' → ' . $bookAfter['stok_tersedia'];
                }
            } else {
                Repository::delete($table, $idInt);
            }

            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'delete',
                'tabel' => $table,
                'id' => $idInt,
                'hasil' => 'berhasil',
                'sebelum' => $row,
                'sesudah' => null,
                'pesan' => null,
            ]);
            StateStore::clear($userId);

            $details = Formatter::record($table, $row);
            Telegram::send($chatId, "✅ Berhasil menghapus $label #$idInt\n\n$details" . ($stokLine ?? ''));
        } catch (PDOException $e) {
            Repository::rollBack();
            $errMsg = Router::handleDbError($e, 'delete', $table);
            Logger::activity([
                'telegram_id' => $userId,
                'nama' => Router::userName(),
                'aksi' => 'delete',
                'tabel' => $table,
                'id' => $idInt,
                'hasil' => 'gagal',
                'sebelum' => $row,
                'sesudah' => null,
                'pesan' => $errMsg,
            ]);
            StateStore::clear($userId);

            $reply = "❌ Gagal menghapus $label #$idInt\nAlasan: $errMsg";
            if ($table === 'anggota' && (int) ($e->errorInfo[1] ?? 0) === 1451) {
                $reply .= "\nSaran: ubah status anggota menjadi NONAKTIF lewat /update.";
            }
            Telegram::send($chatId, $reply);
        } catch (Throwable $e) {
            Repository::rollBack();
            Logger::error($e->getMessage(), ['aksi' => 'delete', 'tabel' => $table, 'id' => $idInt]);
            StateStore::clear($userId);
            Telegram::send($chatId, "❌ Gagal menghapus $label #$idInt\nAlasan: Terjadi kesalahan sistem.");
        }
    }

    public static function callback(int $userId, int $chatId, array $state, string $type, string $value): void
    {
        if (($state['step'] ?? '') !== 'pick_table' || $type !== 't') {
            Telegram::send($chatId, 'Pilihan tombol tidak sesuai langkah saat ini.');
            return;
        }

        $tables = Repository::tables();
        if (!isset($tables[$value]) || !($tables[$value]['writable'] ?? false)) {
            Telegram::send($chatId, 'Tabel tidak valid.');
            return;
        }

        $state['table'] = $value;
        $state['step'] = 'ask_id';
        StateStore::put($userId, $state);

        $label = strtolower((string) $tables[$value]['label']);
        Telegram::send($chatId, "Masukkan ID $label yang akan dihapus (akan langsung dihapus):");
    }
}
