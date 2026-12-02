<?php
declare(strict_types=1);

// type: string | int | decimal | enum | ref
$kontak = [
    'telepon' => ['label' => 'Telepon', 'type' => 'string', 'max' => 25, 'required' => false],
    'alamat'  => ['label' => 'Alamat', 'type' => 'string', 'max' => 255, 'required' => false],
];
$teks = fn(string $label, int $max) =>
    ['label' => $label, 'type' => 'string', 'max' => $max, 'required' => true];

return [
    'anggota' => [
        'label' => 'Anggota', 'pk' => 'id_anggota', 'writable' => true,
        'insert' => ['nama_anggota', 'telepon', 'alamat'],
        'update' => ['nama_anggota', 'telepon', 'alamat', 'status'],
        'fields' => [
            'nama_anggota' => $teks('Nama anggota', 100),
            ...$kontak,
            'status' => ['label' => 'Status', 'type' => 'enum',
                         'options' => ['AKTIF', 'NONAKTIF'], 'required' => true],
        ],
    ],
    'buku' => [
        'label' => 'Buku', 'pk' => 'id_buku', 'writable' => true,
        'insert' => ['kode_buku', 'judul', 'pengarang', 'penerbit', 'tahun_terbit', 'kategori', 'stok_minimum'],
        'update' => ['kode_buku', 'judul', 'pengarang', 'penerbit', 'tahun_terbit', 'kategori', 'stok_minimum'],
        'fields' => [
            'kode_buku'    => $teks('Kode buku', 20),
            'judul'        => $teks('Judul', 150),
            'pengarang'    => $teks('Pengarang', 100),
            'penerbit'     => $teks('Penerbit', 100),
            'tahun_terbit' => ['label' => 'Tahun terbit', 'type' => 'int', 'min' => 1000, 'max' => 2100, 'required' => true],
            'kategori'     => $teks('Kategori', 50),
            'stok_minimum' => ['label' => 'Stok minimum', 'type' => 'int', 'min' => 0, 'max' => 2147483647, 'required' => true],
        ],
    ],
    'pemasok' => [
        'label' => 'Pemasok', 'pk' => 'id_pemasok', 'writable' => true,
        'insert' => ['nama_pemasok', 'telepon', 'alamat'],
        'update' => ['nama_pemasok', 'telepon', 'alamat'],
        'fields' => ['nama_pemasok' => $teks('Nama pemasok', 100), ...$kontak],
    ],
    'pengadaan' => [
        'label' => 'Pengadaan', 'pk' => 'id_pengadaan', 'writable' => true,
        'insert' => ['id_pemasok', 'id_buku', 'jumlah', 'harga_beli'],
        'update' => ['id_pemasok', 'jumlah', 'harga_beli'],
        'fields' => [
            'id_pemasok' => ['label' => 'ID pemasok', 'type' => 'ref', 'ref' => 'pemasok', 'required' => true],
            'id_buku'    => ['label' => 'ID buku', 'type' => 'ref', 'ref' => 'buku', 'required' => true],
            'jumlah'     => ['label' => 'Jumlah', 'type' => 'int', 'min' => 1, 'max' => 2147483647, 'required' => true],
            'harga_beli' => ['label' => 'Harga beli (contoh 85000)', 'type' => 'decimal', 'required' => true],
        ],
    ],
    'peminjaman' => [
        'label' => 'Peminjaman', 'pk' => 'id_peminjaman', 'writable' => false,
        'insert' => [], 'update' => [], 'fields' => [],
    ],
    'mutasi_stok_buku' => [
        'label' => 'Mutasi stok', 'pk' => 'id_mutasi', 'writable' => false,
        'insert' => [], 'update' => [], 'fields' => [],
    ],
];
