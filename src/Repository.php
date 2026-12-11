<?php
declare(strict_types=1);

final class Repository
{
    /** @var array<string, array>|null */
    private static ?array $tablesCache = null;

    public static function tables(): array
    {
        if (self::$tablesCache === null) {
            self::$tablesCache = require __DIR__ . '/tables.php';
        }
        return self::$tablesCache;
    }

    public static function find(string $t, int $id): ?array
    {
        $def = self::tableDef($t);
        $pk = $def['pk'];

        $sql = match ($t) {
            'pengadaan' => "SELECT pg.*, b.judul AS judul_buku, p.nama_pemasok
                            FROM `pengadaan` pg
                            LEFT JOIN `buku` b ON b.id_buku = pg.id_buku
                            LEFT JOIN `pemasok` p ON p.id_pemasok = pg.id_pemasok
                            WHERE pg.`$pk` = ? LIMIT 1",
            'peminjaman' => "SELECT pm.*, a.nama_anggota, b.judul AS judul_buku
                             FROM `peminjaman` pm
                             LEFT JOIN `anggota` a ON a.id_anggota = pm.id_anggota
                             LEFT JOIN `buku` b ON b.id_buku = pm.id_buku
                             WHERE pm.`$pk` = ? LIMIT 1",
            'mutasi_stok_buku' => "SELECT m.*, b.judul AS judul_buku
                                   FROM `mutasi_stok_buku` m
                                   LEFT JOIN `buku` b ON b.id_buku = m.id_buku
                                   WHERE m.`$pk` = ? LIMIT 1",
            default => "SELECT * FROM `$t` WHERE `$pk` = ? LIMIT 1",
        };

        $stmt = Database::pdo()->prepare($sql);
        $stmt->execute([$id]);
        $row = $stmt->fetch();

        return is_array($row) ? $row : null;
    }

    public static function page(string $t, int $page, ?string $q): array
    {
        $def = self::tableDef($t);
        $pk = $def['pk'];
        $pageSize = max(1, (int) Config::get('PAGE_SIZE', '5'));
        $page = max(1, $page);
        $offset = ($page - 1) * $pageSize;

        $qTrimmed = $q !== null ? trim($q) : '';
        $hasQuery = $qTrimmed !== '';
        $like = '';
        if ($hasQuery) {
            $escaped = str_replace(['\\', '%', '_'], ['\\\\', '\\%', '\\_'], $qTrimmed);
            $like = '%' . $escaped . '%';
        }

        [$fromClause, $selectClause, $whereClause, $params] = self::buildPageParts($t, $pk, $hasQuery, $like);

        $countSql = "SELECT COUNT(*) AS cnt $fromClause $whereClause";
        $countStmt = Database::pdo()->prepare($countSql);
        $countStmt->execute($params);
        $total = (int) ($countStmt->fetchColumn() ?: 0);

        $orderCol = match ($t) {
            'pengadaan' => "pg.`$pk`",
            'peminjaman' => "pm.`$pk`",
            'mutasi_stok_buku' => "m.`$pk`",
            default => "`$pk`",
        };

        $dataSql = "SELECT $selectClause $fromClause $whereClause ORDER BY $orderCol ASC LIMIT ? OFFSET ?";
        $dataStmt = Database::pdo()->prepare($dataSql);
        $idx = 1;
        foreach ($params as $param) {
            $dataStmt->bindValue($idx++, $param, PDO::PARAM_STR);
        }
        $dataStmt->bindValue($idx++, $pageSize, PDO::PARAM_INT);
        $dataStmt->bindValue($idx, $offset, PDO::PARAM_INT);
        $dataStmt->execute();
        $rows = $dataStmt->fetchAll();

        return [
            'rows' => is_array($rows) ? $rows : [],
            'total' => $total,
        ];
    }

    public static function insert(string $t, array $data): int
    {
        $def = self::writableTableDef($t);
        $allowedCols = $def['insert'];
        if ($allowedCols === []) {
            throw new InvalidArgumentException("Tabel $t tidak mendukung insert");
        }

        $cols = [];
        $placeholders = [];
        $values = [];
        foreach ($allowedCols as $col) {
            if (!array_key_exists($col, $data)) {
                continue;
            }
            $cols[] = "`$col`";
            $placeholders[] = '?';
            $values[] = $data[$col];
        }

        if ($cols === []) {
            throw new InvalidArgumentException("Tidak ada kolom valid untuk insert ke $t");
        }

        $sql = sprintf(
            'INSERT INTO `%s` (%s) VALUES (%s)',
            $t,
            implode(', ', $cols),
            implode(', ', $placeholders)
        );
        $stmt = Database::pdo()->prepare($sql);
        $stmt->execute($values);

        return (int) Database::pdo()->lastInsertId();
    }

    public static function update(string $t, int $id, string $col, mixed $val): void
    {
        $def = self::writableTableDef($t);
        if (!in_array($col, $def['update'], true)) {
            throw new InvalidArgumentException("Kolom $col tidak bisa diubah pada $t");
        }
        if ($t === 'buku' && in_array($col, ['stok_total', 'stok_tersedia'], true)) {
            throw new InvalidArgumentException('Kolom stok tidak boleh diubah langsung');
        }

        $pk = $def['pk'];
        $sql = "UPDATE `$t` SET `$col` = ? WHERE `$pk` = ?";
        $stmt = Database::pdo()->prepare($sql);
        $stmt->execute([$val, $id]);
    }

    public static function delete(string $t, int $id): void
    {
        $def = self::writableTableDef($t);
        $pk = $def['pk'];
        $sql = "DELETE FROM `$t` WHERE `$pk` = ?";
        $stmt = Database::pdo()->prepare($sql);
        $stmt->execute([$id]);
    }

    public static function beginTransaction(): void
    {
        Database::pdo()->beginTransaction();
    }

    public static function commit(): void
    {
        if (Database::pdo()->inTransaction()) {
            Database::pdo()->commit();
        }
    }

    public static function rollBack(): void
    {
        try {
            if (Database::pdo()->inTransaction()) {
                Database::pdo()->rollBack();
            }
        } catch (Throwable) {
        }
    }

    public static function lockBookStock(int $bookId): ?array
    {
        $stmt = Database::pdo()->prepare(
            'SELECT id_buku, judul, stok_total, stok_tersedia FROM `buku` WHERE id_buku = ? FOR UPDATE'
        );
        $stmt->execute([$bookId]);
        $row = $stmt->fetch();
        return is_array($row) ? $row : null;
    }

    public static function findMutasiByPengadaan(int $pengadaanId): ?array
    {
        $stmt = Database::pdo()->prepare(
            'SELECT * FROM `mutasi_stok_buku` WHERE `id_pengadaan` = ? LIMIT 1'
        );
        $stmt->execute([$pengadaanId]);
        $row = $stmt->fetch();
        return is_array($row) ? $row : null;
    }

    private static function tableDef(string $t): array
    {
        $tables = self::tables();
        if (!isset($tables[$t])) {
            throw new InvalidArgumentException("Tabel tidak dikenal: $t");
        }
        return $tables[$t];
    }

    private static function writableTableDef(string $t): array
    {
        $def = self::tableDef($t);
        if (!($def['writable'] ?? false)) {
            throw new InvalidArgumentException("Tabel $t bersifat hanya-baca");
        }
        return $def;
    }

    /**
     * @return array{0: string, 1: string, 2: string, 3: list<string>}
     */
    private static function buildPageParts(string $t, string $pk, bool $hasQuery, string $like): array
    {
        return match ($t) {
            'anggota' => [
                'FROM `anggota`',
                '*',
                $hasQuery ? 'WHERE `nama_anggota` LIKE ?' : '',
                $hasQuery ? [$like] : [],
            ],
            'buku' => [
                'FROM `buku`',
                '*',
                $hasQuery ? 'WHERE `judul` LIKE ?' : '',
                $hasQuery ? [$like] : [],
            ],
            'pemasok' => [
                'FROM `pemasok`',
                '*',
                $hasQuery ? 'WHERE `nama_pemasok` LIKE ?' : '',
                $hasQuery ? [$like] : [],
            ],
            'pengadaan' => [
                'FROM `pengadaan` pg LEFT JOIN `buku` b ON b.id_buku = pg.id_buku LEFT JOIN `pemasok` p ON p.id_pemasok = pg.id_pemasok',
                'pg.*, b.judul AS judul_buku, p.nama_pemasok',
                $hasQuery ? 'WHERE (b.judul LIKE ? OR p.nama_pemasok LIKE ?)' : '',
                $hasQuery ? [$like, $like] : [],
            ],
            'peminjaman' => [
                'FROM `peminjaman` pm LEFT JOIN `anggota` a ON a.id_anggota = pm.id_anggota LEFT JOIN `buku` b ON b.id_buku = pm.id_buku',
                'pm.*, a.nama_anggota, b.judul AS judul_buku',
                $hasQuery ? 'WHERE (a.nama_anggota LIKE ? OR b.judul LIKE ?)' : '',
                $hasQuery ? [$like, $like] : [],
            ],
            'mutasi_stok_buku' => [
                'FROM `mutasi_stok_buku` m LEFT JOIN `buku` b ON b.id_buku = m.id_buku',
                'm.*, b.judul AS judul_buku',
                $hasQuery ? 'WHERE b.judul LIKE ?' : '',
                $hasQuery ? [$like] : [],
            ],
            default => throw new InvalidArgumentException("Tabel tidak dikenal: $t"),
        };
    }
}
