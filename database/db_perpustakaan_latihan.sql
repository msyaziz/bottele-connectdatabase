-- phpMyAdmin SQL Dump
-- version 5.2.3
-- https://www.phpmyadmin.net/
--
-- Host: localhost
-- Generation Time: Dec 01, 2026 at 08:50 PM
-- Server version: 10.11.16-MariaDB-log
-- PHP Version: 8.4.26

SET SQL_MODE = "NO_AUTO_VALUE_ON_ZERO";
START TRANSACTION;
SET time_zone = "+00:00";


/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;

--
-- Database: `db_perpustakaan_latihan`
--

DELIMITER $$
--
-- Procedures
--
CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_kembalikan_buku` (IN `p_id_peminjaman` BIGINT UNSIGNED)   BEGIN
    DECLARE v_id_buku BIGINT UNSIGNED DEFAULT NULL;
    DECLARE v_status VARCHAR(15) DEFAULT NULL;
    DECLARE v_jatuh_tempo DATETIME;
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_sekarang DATETIME;
    DECLARE v_hari_terlambat INT DEFAULT 0;
    DECLARE v_tarif_denda DECIMAL(15,2) DEFAULT 1000.00;
    DECLARE v_denda DECIMAL(15,2) DEFAULT 0.00;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    -- Kunci baris peminjaman lebih dulu.
    BEGIN
        DECLARE CONTINUE HANDLER FOR NOT FOUND
            SET v_id_buku = NULL;

        SELECT id_buku, status, tanggal_jatuh_tempo
        INTO v_id_buku, v_status, v_jatuh_tempo
        FROM peminjaman
        WHERE id_peminjaman = p_id_peminjaman
        FOR UPDATE;
    END;

    IF v_id_buku IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Data peminjaman tidak ditemukan';
    END IF;

    IF v_status = 'DIKEMBALIKAN' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku sudah dikembalikan sebelumnya';
    END IF;

    -- Kunci stok buku.
    SELECT stok_tersedia
    INTO v_stok_awal
    FROM buku
    WHERE id_buku = v_id_buku
    FOR UPDATE;

    SET v_sekarang = NOW();
    SET v_hari_terlambat = GREATEST(
        DATEDIFF(DATE(v_sekarang), DATE(v_jatuh_tempo)), 0
    );
    SET v_denda = v_hari_terlambat * v_tarif_denda;

    UPDATE peminjaman
    SET status = 'DIKEMBALIKAN',
        tanggal_kembali = v_sekarang,
        denda = v_denda
    WHERE id_peminjaman = p_id_peminjaman;

    UPDATE buku
    SET stok_tersedia = stok_tersedia + 1
    WHERE id_buku = v_id_buku;

    INSERT INTO mutasi_stok_buku (
        id_buku, jenis, jumlah, stok_sebelum, stok_sesudah, id_peminjaman
    )
    VALUES (
        v_id_buku, 'KEMBALI', 1,
        v_stok_awal, v_stok_awal + 1, p_id_peminjaman
    );

    COMMIT;

    SELECT
        p_id_peminjaman AS id_peminjaman,
        v_id_buku AS id_buku,
        v_hari_terlambat AS hari_terlambat,
        v_denda AS denda,
        v_stok_awal AS stok_sebelum,
        v_stok_awal + 1 AS stok_sesudah;
END$$

CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_pinjam_buku` (IN `p_id_anggota` BIGINT UNSIGNED, IN `p_id_buku` BIGINT UNSIGNED, IN `p_lama_hari` INT)   BEGIN
    DECLARE v_status_anggota VARCHAR(10) DEFAULT NULL;
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_pinjaman_aktif INT DEFAULT 0;
    DECLARE v_maks_pinjam INT DEFAULT 3;
    DECLARE v_id_peminjaman BIGINT UNSIGNED;
    DECLARE v_sekarang DATETIME;
    DECLARE v_jatuh_tempo DATETIME;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    IF p_lama_hari IS NULL OR p_lama_hari < 1 OR p_lama_hari > 30 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Lama pinjam harus 1 sampai 30 hari';
    END IF;

    -- Kunci baris anggota supaya pengecekan batas pinjam tidak balapan
    -- (race condition) saat anggota yang sama meminjam bersamaan.
    BEGIN
        DECLARE CONTINUE HANDLER FOR NOT FOUND
            SET v_status_anggota = NULL;

        SELECT status
        INTO v_status_anggota
        FROM anggota
        WHERE id_anggota = p_id_anggota
        FOR UPDATE;
    END;

    IF v_status_anggota IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Anggota tidak ditemukan';
    END IF;

    IF v_status_anggota <> 'AKTIF' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Anggota tidak aktif';
    END IF;

    SELECT COUNT(*)
    INTO v_pinjaman_aktif
    FROM peminjaman
    WHERE id_anggota = p_id_anggota
      AND status = 'DIPINJAM';

    IF v_pinjaman_aktif >= v_maks_pinjam THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Batas maksimal 3 buku sedang dipinjam telah tercapai';
    END IF;

    -- Baca sekaligus kunci stok buku.
    BEGIN
        DECLARE CONTINUE HANDLER FOR NOT FOUND
            SET v_stok_awal = NULL;

        SELECT stok_tersedia
        INTO v_stok_awal
        FROM buku
        WHERE id_buku = p_id_buku
        FOR UPDATE;
    END;

    IF v_stok_awal IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku tidak ditemukan';
    END IF;

    IF v_stok_awal < 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Stok buku tidak tersedia';
    END IF;

    SET v_sekarang = NOW();
    SET v_jatuh_tempo = DATE_ADD(v_sekarang, INTERVAL p_lama_hari DAY);

    INSERT INTO peminjaman (
        tanggal_pinjam, tanggal_jatuh_tempo, id_anggota, id_buku
    )
    VALUES (v_sekarang, v_jatuh_tempo, p_id_anggota, p_id_buku);

    SET v_id_peminjaman = LAST_INSERT_ID();

    UPDATE buku
    SET stok_tersedia = stok_tersedia - 1
    WHERE id_buku = p_id_buku;

    INSERT INTO mutasi_stok_buku (
        id_buku, jenis, jumlah, stok_sebelum, stok_sesudah, id_peminjaman
    )
    VALUES (
        p_id_buku, 'PINJAM', 1,
        v_stok_awal, v_stok_awal - 1, v_id_peminjaman
    );

    COMMIT;

    SELECT
        v_id_peminjaman AS id_peminjaman,
        p_id_anggota AS id_anggota,
        p_id_buku AS id_buku,
        v_sekarang AS tanggal_pinjam,
        v_jatuh_tempo AS tanggal_jatuh_tempo,
        v_stok_awal AS stok_sebelum,
        v_stok_awal - 1 AS stok_sesudah;
END$$

CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_tambah_stok_pengadaan` (IN `p_id_pemasok` BIGINT UNSIGNED, IN `p_id_buku` BIGINT UNSIGNED, IN `p_jumlah` INT, IN `p_harga_beli` DECIMAL(15,2))   BEGIN
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_id_pengadaan BIGINT UNSIGNED;

    -- Batalkan transaksi jika ada kesalahan.
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    IF p_jumlah IS NULL OR p_jumlah <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Jumlah pengadaan harus lebih dari nol';
    END IF;

    IF p_harga_beli IS NULL OR p_harga_beli <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Harga beli harus lebih dari nol';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pemasok WHERE id_pemasok = p_id_pemasok
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Pemasok tidak ditemukan';
    END IF;

    -- Baca sekaligus kunci baris buku.
    BEGIN
        DECLARE CONTINUE HANDLER FOR NOT FOUND
            SET v_stok_awal = NULL;

        SELECT stok_tersedia
        INTO v_stok_awal
        FROM buku
        WHERE id_buku = p_id_buku
        FOR UPDATE;
    END;

    IF v_stok_awal IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku tidak ditemukan';
    END IF;

    INSERT INTO pengadaan (id_pemasok, id_buku, jumlah, harga_beli)
    VALUES (p_id_pemasok, p_id_buku, p_jumlah, p_harga_beli);

    SET v_id_pengadaan = LAST_INSERT_ID();

    UPDATE buku
    SET stok_total = stok_total + p_jumlah,
        stok_tersedia = stok_tersedia + p_jumlah
    WHERE id_buku = p_id_buku;

    INSERT INTO mutasi_stok_buku (
        id_buku, jenis, jumlah, stok_sebelum, stok_sesudah, id_pengadaan
    )
    VALUES (
        p_id_buku, 'PENGADAAN', p_jumlah,
        v_stok_awal, v_stok_awal + p_jumlah, v_id_pengadaan
    );

    COMMIT;

    SELECT
        v_id_pengadaan AS id_pengadaan,
        p_id_buku AS id_buku,
        p_jumlah AS jumlah_masuk,
        v_stok_awal AS stok_sebelum,
        v_stok_awal + p_jumlah AS stok_sesudah;
END$$

DELIMITER ;

-- --------------------------------------------------------

--
-- Table structure for table `anggota`
--

CREATE TABLE `anggota` (
  `id_anggota` bigint(20) UNSIGNED NOT NULL,
  `nama_anggota` varchar(100) NOT NULL,
  `telepon` varchar(25) DEFAULT NULL,
  `alamat` varchar(255) DEFAULT NULL,
  `tanggal_daftar` datetime NOT NULL DEFAULT current_timestamp(),
  `status` enum('AKTIF','NONAKTIF') NOT NULL DEFAULT 'AKTIF'
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

--
-- Dumping data for table `anggota`
--

INSERT INTO `anggota` (`id_anggota`, `nama_anggota`, `telepon`, `alamat`, `tanggal_daftar`, `status`) VALUES
(1, 'Eko Saputra 001', '085413081613', 'Jl. Kenanga No. 110, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(2, 'Fitri Santoso 011', '086126987669', 'Jl. Garuda No. 26, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(3, 'Joko Hidayat 021', '085728981714', 'Jl. Kenanga No. 98, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(4, 'Andi Lestari 031', '089545674621', 'Jl. Melati No. 102, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(5, 'Andi Santoso 041', '080425205072', 'Jl. Sudirman No. 8, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(6, 'Dewi Permata 051', '089556318716', 'Jl. Melati No. 36, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(7, 'Hana Saputra 061', '084425803892', 'Jl. Sudirman No. 154, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(8, 'Fitri Utami 071', '089596884697', 'Jl. Cendana No. 19, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(9, 'Budi Permata 081', '085420977282', 'Jl. Diponegoro No. 35, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(10, 'Eko Saputra 091', '085394617873', 'Jl. Kenanga No. 83, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(11, 'Joko Santoso 002', '082354312830', 'Jl. Diponegoro No. 197, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(12, 'Fitri Lestari 012', '087794515339', 'Jl. Mawar No. 53, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(13, 'Joko Setiawan 022', '087702017182', 'Jl. Melati No. 10, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(14, 'Joko Hidayat 032', '084801081814', 'Jl. Garuda No. 33, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(15, 'Hana Kusuma 042', '082896395738', 'Jl. Anggrek No. 200, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(16, 'Dewi Lestari 052', '080540437382', 'Jl. Cendana No. 139, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(17, 'Gilang Setiawan 062', '088144860452', 'Jl. Kenanga No. 156, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(18, 'Eko Utami 072', '083307303873', 'Jl. Flamboyan No. 68, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(19, 'Eko Santoso 082', '080548835546', 'Jl. Garuda No. 146, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(20, 'Dewi Kusuma 092', '081887579208', 'Jl. Melati No. 176, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(21, 'Joko Wijaya 003', '088478267582', 'Jl. Kenanga No. 143, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(22, 'Joko Pratama 013', '087042562316', 'Jl. Kenanga No. 55, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(23, 'Indra Utami 023', '081445116979', 'Jl. Flamboyan No. 176, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(24, 'Dewi Utami 033', '086686149292', 'Jl. Mawar No. 120, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(25, 'Dewi Setiawan 043', '086814857103', 'Jl. Cendana No. 120, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(26, 'Budi Utami 053', '082882071903', 'Jl. Mawar No. 150, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(27, 'Fitri Utami 063', '081599198907', 'Jl. Flamboyan No. 178, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(28, 'Eko Lestari 073', '087487573481', 'Jl. Melati No. 16, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(29, 'Hana Lestari 083', '080327036977', 'Jl. Anggrek No. 127, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(30, 'Hana Wijaya 093', '086937314697', 'Jl. Kenanga No. 72, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(31, 'Fitri Pratama 004', '085790839908', 'Jl. Garuda No. 177, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(32, 'Fitri Saputra 014', '081369370558', 'Jl. Mawar No. 70, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(33, 'Dewi Setiawan 024', '088504997890', 'Jl. Kenanga No. 171, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(34, 'Fitri Kusuma 034', '084447204484', 'Jl. Anggrek No. 35, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(35, 'Dewi Kusuma 044', '081817919557', 'Jl. Melati No. 147, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(36, 'Citra Hidayat 054', '084507170547', 'Jl. Garuda No. 36, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(37, 'Dewi Wijaya 064', '087242661395', 'Jl. Cendana No. 153, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(38, 'Joko Utami 074', '086203611843', 'Jl. Diponegoro No. 7, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(39, 'Andi Wijaya 084', '088222327510', 'Jl. Melati No. 115, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(40, 'Fitri Pratama 094', '086459071213', 'Jl. Mawar No. 125, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(41, 'Andi Utami 005', '085190893956', 'Jl. Flamboyan No. 162, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(42, 'Gilang Santoso 015', '082751859959', 'Jl. Melati No. 58, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(43, 'Andi Setiawan 025', '089143337234', 'Jl. Cendana No. 26, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(44, 'Budi Pratama 035', '087513902548', 'Jl. Merpati No. 183, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(45, 'Fitri Setiawan 045', '087734453554', 'Jl. Mawar No. 99, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(46, 'Dewi Setiawan 055', '085209028036', 'Jl. Sudirman No. 123, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(47, 'Joko Setiawan 065', '088077004252', 'Jl. Anggrek No. 31, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(48, 'Fitri Permata 075', '089289271029', 'Jl. Melati No. 61, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(49, 'Eko Kusuma 085', '081579582068', 'Jl. Garuda No. 53, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(50, 'Fitri Permata 095', '082150953022', 'Jl. Anggrek No. 16, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(51, 'Fitri Utami 006', '088434281282', 'Jl. Mawar No. 6, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(52, 'Joko Lestari 016', '085905991248', 'Jl. Mawar No. 155, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(53, 'Dewi Pratama 026', '080831135279', 'Jl. Anggrek No. 147, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(54, 'Budi Lestari 036', '088918588402', 'Jl. Merpati No. 156, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(55, 'Hana Lestari 046', '081466110294', 'Jl. Diponegoro No. 18, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(56, 'Dewi Santoso 056', '082286707416', 'Jl. Sudirman No. 101, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(57, 'Eko Wijaya 066', '082652586291', 'Jl. Anggrek No. 177, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(58, 'Dewi Utami 076', '086304623499', 'Jl. Sudirman No. 78, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(59, 'Gilang Wijaya 086', '085407049409', 'Jl. Garuda No. 21, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(60, 'Andi Permata 096', '087066747292', 'Jl. Garuda No. 131, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(61, 'Andi Wijaya 007', '083841021558', 'Jl. Diponegoro No. 140, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(62, 'Hana Saputra 017', '083465757969', 'Jl. Anggrek No. 133, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(63, 'Eko Permata 027', '083597083113', 'Jl. Melati No. 83, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(64, 'Gilang Utami 037', '080553606022', 'Jl. Diponegoro No. 95, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(65, 'Eko Utami 047', '080911955936', 'Jl. Anggrek No. 61, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(66, 'Joko Pratama 057', '083695309966', 'Jl. Garuda No. 90, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(67, 'Budi Wijaya 067', '085622895653', 'Jl. Merpati No. 94, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(68, 'Hana Kusuma 077', '089016580310', 'Jl. Cendana No. 197, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(69, 'Fitri Utami 087', '080129445763', 'Jl. Diponegoro No. 118, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(70, 'Andi Permata 097', '088377494223', 'Jl. Flamboyan No. 174, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(71, 'Joko Setiawan 008', '089214108492', 'Jl. Garuda No. 23, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(72, 'Indra Santoso 018', '085540929944', 'Jl. Cendana No. 32, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(73, 'Andi Setiawan 028', '085658064443', 'Jl. Diponegoro No. 55, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(74, 'Budi Santoso 038', '086740753452', 'Jl. Mawar No. 159, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(75, 'Andi Kusuma 048', '082094153558', 'Jl. Melati No. 163, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(76, 'Fitri Lestari 058', '085490944381', 'Jl. Melati No. 154, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(77, 'Gilang Permata 068', '088896825461', 'Jl. Garuda No. 167, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(78, 'Indra Pratama 078', '086357651023', 'Jl. Melati No. 87, Malang', '2026-11-08 19:15:47', 'AKTIF'),
(79, 'Eko Santoso 088', '089869359833', 'Jl. Cendana No. 111, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(80, 'Gilang Lestari 098', '086231636401', 'Jl. Kenanga No. 70, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(81, 'Andi Pratama 009', '081203010819', 'Jl. Cendana No. 33, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(82, 'Andi Lestari 019', '081445447394', 'Jl. Diponegoro No. 91, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(83, 'Citra Santoso 029', '085816001878', 'Jl. Flamboyan No. 75, Bekasi', '2026-11-08 19:15:47', 'AKTIF'),
(84, 'Indra Wijaya 039', '084618499069', 'Jl. Mawar No. 58, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(85, 'Citra Wijaya 049', '089131448929', 'Jl. Flamboyan No. 150, Surabaya', '2026-11-08 19:15:47', 'AKTIF'),
(86, 'Joko Lestari 059', '081290810081', 'Jl. Diponegoro No. 104, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(87, 'Gilang Permata 069', '084656233391', 'Jl. Sudirman No. 126, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(88, 'Hana Wijaya 079', '087458278478', 'Jl. Merpati No. 167, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(89, 'Budi Permata 089', '085842808546', 'Jl. Mawar No. 24, Jakarta', '2026-11-08 19:15:47', 'AKTIF'),
(90, 'Joko Kusuma 099', '081379750288', 'Jl. Sudirman No. 2, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(91, 'Indra Lestari 010', '086489626184', 'Jl. Flamboyan No. 84, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(92, 'Andi Wijaya 020', '087331532954', 'Jl. Flamboyan No. 46, Depok', '2026-11-08 19:15:47', 'AKTIF'),
(93, 'Hana Permata 030', '084972367011', 'Jl. Diponegoro No. 7, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(94, 'Budi Permata 040', '089955259757', 'Jl. Flamboyan No. 71, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(95, 'Gilang Santoso 050', '081224592711', 'Jl. Kenanga No. 8, Semarang', '2026-11-08 19:15:47', 'AKTIF'),
(96, 'Gilang Pratama 060', '083882707444', 'Jl. Garuda No. 165, Bogor', '2026-11-08 19:15:47', 'AKTIF'),
(97, 'Budi Santoso 070', '086935084608', 'Jl. Kenanga No. 38, Bandung', '2026-11-08 19:15:47', 'AKTIF'),
(98, 'Dewi Lestari 080', '089554923129', 'Jl. Mawar No. 1, Yogyakarta', '2026-11-08 19:15:47', 'AKTIF'),
(99, 'Eko Kusuma 090', '089867228148', 'Jl. Diponegoro No. 192, Tangerang', '2026-11-08 19:15:47', 'AKTIF'),
(100, 'Dewi Lestari 100', '081892594016', 'Jl. Mawar No. 73, Surabaya', '2026-11-08 19:15:47', 'AKTIF');

-- --------------------------------------------------------

--
-- Table structure for table `buku`
--

CREATE TABLE `buku` (
  `id_buku` bigint(20) UNSIGNED NOT NULL,
  `kode_buku` varchar(20) NOT NULL,
  `judul` varchar(150) NOT NULL,
  `pengarang` varchar(100) NOT NULL,
  `penerbit` varchar(100) NOT NULL,
  `tahun_terbit` smallint(6) NOT NULL,
  `kategori` varchar(50) NOT NULL,
  `stok_total` int(11) NOT NULL DEFAULT 0,
  `stok_tersedia` int(11) NOT NULL DEFAULT 0,
  `stok_minimum` int(11) NOT NULL DEFAULT 0
) ;

--
-- Dumping data for table `buku`
--

INSERT INTO `buku` (`id_buku`, `kode_buku`, `judul`, `pengarang`, `penerbit`, `tahun_terbit`, `kategori`, `stok_total`, `stok_tersedia`, `stok_minimum`) VALUES
(1, 'BK-206ab7cfdb6e11f1', 'Matematika Diskrit Jilid 001', 'Andi Utami', 'Tunas Bangsa', 2022, 'Ekonomi', 0, 0, 6),
(2, 'BK-206ac481db6e11f1', 'Kecerdasan Buatan Jilid 011', 'Budi Pratama', 'Karya Cendekia', 2012, 'Teknologi', 10, 10, 6),
(3, 'BK-206aca46db6e11f1', 'Basis Data Jilid 021', 'Andi Kusuma', 'Cahaya Ilmu', 2024, 'Sains', 10, 10, 5),
(4, 'BK-206acddedb6e11f1', 'Jaringan Komputer Jilid 031', 'Indra Kusuma', 'Karya Cendekia', 2017, 'Sains', 0, 0, 3),
(5, 'BK-206ad164db6e11f1', 'Jaringan Komputer Jilid 041', 'Fitri Saputra', 'Pustaka Nusantara', 2016, 'Teknologi', 0, 0, 9),
(6, 'BK-206ad3c4db6e11f1', 'Ekonomi Mikro Jilid 051', 'Eko Wijaya', 'Bintang Literasi', 2020, 'Sains', 0, 0, 10),
(7, 'BK-206ad588db6e11f1', 'Manajemen Proyek Jilid 061', 'Eko Utami', 'Mitra Aksara', 2023, 'Teknologi', 0, 0, 2),
(8, 'BK-206ad77adb6e11f1', 'Pemrograman Dasar Jilid 071', 'Joko Santoso', 'Mitra Aksara', 2015, 'Ekonomi', 0, 0, 4),
(9, 'BK-206ad9a6db6e11f1', 'Kecerdasan Buatan Jilid 081', 'Andi Santoso', 'Pustaka Nusantara', 2017, 'Sains', 0, 0, 9),
(10, 'BK-206adb3ddb6e11f1', 'Jaringan Komputer Jilid 091', 'Eko Santoso', 'Tunas Bangsa', 2015, 'Teknologi', 0, 0, 6),
(11, 'BK-206adcdcdb6e11f1', 'Jaringan Komputer Jilid 002', 'Joko Utami', 'Cahaya Ilmu', 2014, 'Teknologi', 0, 0, 4),
(12, 'BK-206ade66db6e11f1', 'Kecerdasan Buatan Jilid 012', 'Andi Lestari', 'Tunas Bangsa', 2008, 'Sastra', 0, 0, 9),
(13, 'BK-206adfe9db6e11f1', 'Matematika Diskrit Jilid 022', 'Indra Hidayat', 'Karya Cendekia', 2024, 'Sejarah', 0, 0, 7),
(14, 'BK-206ae151db6e11f1', 'Kecerdasan Buatan Jilid 032', 'Indra Santoso', 'Bintang Literasi', 2024, 'Sejarah', 0, 0, 9),
(15, 'BK-206ae2b8db6e11f1', 'Basis Data Jilid 042', 'Citra Utami', 'Tunas Bangsa', 2013, 'Ekonomi', 0, 0, 6),
(16, 'BK-206ae48ddb6e11f1', 'Pemrograman Dasar Jilid 052', 'Hana Permata', 'Mitra Aksara', 2005, 'Ekonomi', 0, 0, 4),
(17, 'BK-206ae669db6e11f1', 'Ekonomi Mikro Jilid 062', 'Gilang Utami', 'Karya Cendekia', 2006, 'Teknologi', 0, 0, 10),
(18, 'BK-206ae7f1db6e11f1', 'Sejarah Indonesia Jilid 072', 'Hana Setiawan', 'Mitra Aksara', 2024, 'Sastra', 0, 0, 3),
(19, 'BK-206ae968db6e11f1', 'Manajemen Proyek Jilid 082', 'Indra Setiawan', 'Tunas Bangsa', 2001, 'Sains', 0, 0, 7),
(20, 'BK-206aead9db6e11f1', 'Manajemen Proyek Jilid 092', 'Fitri Saputra', 'Pustaka Nusantara', 2006, 'Ekonomi', 0, 0, 8),
(21, 'BK-206aec7bdb6e11f1', 'Sastra Nusantara Jilid 003', 'Indra Pratama', 'Mitra Aksara', 2022, 'Sains', 0, 0, 6),
(22, 'BK-206aee19db6e11f1', 'Sastra Nusantara Jilid 013', 'Citra Pratama', 'Bintang Literasi', 2011, 'Sejarah', 0, 0, 2),
(23, 'BK-206aef92db6e11f1', 'Pemrograman Dasar Jilid 023', 'Citra Lestari', 'Cahaya Ilmu', 2018, 'Sejarah', 0, 0, 5),
(24, 'BK-206af0fddb6e11f1', 'Pemrograman Dasar Jilid 033', 'Indra Saputra', 'Pustaka Nusantara', 2006, 'Ekonomi', 0, 0, 8),
(25, 'BK-206af276db6e11f1', 'Manajemen Proyek Jilid 043', 'Budi Wijaya', 'Mitra Aksara', 2019, 'Sejarah', 0, 0, 10),
(26, 'BK-206af3f0db6e11f1', 'Sastra Nusantara Jilid 053', 'Andi Pratama', 'Pustaka Nusantara', 2023, 'Sastra', 0, 0, 10),
(27, 'BK-206af55cdb6e11f1', 'Basis Data Jilid 063', 'Hana Permata', 'Cahaya Ilmu', 2012, 'Sejarah', 0, 0, 6),
(28, 'BK-206af6d6db6e11f1', 'Kecerdasan Buatan Jilid 073', 'Eko Lestari', 'Pustaka Nusantara', 2022, 'Ekonomi', 0, 0, 8),
(29, 'BK-206af852db6e11f1', 'Manajemen Proyek Jilid 083', 'Dewi Pratama', 'Pustaka Nusantara', 2008, 'Sastra', 0, 0, 3),
(30, 'BK-206af9d1db6e11f1', 'Sastra Nusantara Jilid 093', 'Andi Pratama', 'Pustaka Nusantara', 2009, 'Sastra', 0, 0, 8),
(31, 'BK-206afbe7db6e11f1', 'Sastra Nusantara Jilid 004', 'Fitri Kusuma', 'Bintang Literasi', 2022, 'Sastra', 0, 0, 4),
(32, 'BK-206afd81db6e11f1', 'Fisika Modern Jilid 014', 'Fitri Permata', 'Cahaya Ilmu', 2013, 'Ekonomi', 0, 0, 8),
(33, 'BK-206aff3bdb6e11f1', 'Pemrograman Dasar Jilid 024', 'Joko Permata', 'Tunas Bangsa', 2019, 'Teknologi', 0, 0, 6),
(34, 'BK-206b00a7db6e11f1', 'Basis Data Jilid 034', 'Budi Saputra', 'Bintang Literasi', 2011, 'Sastra', 0, 0, 10),
(35, 'BK-206b022cdb6e11f1', 'Basis Data Jilid 044', 'Joko Wijaya', 'Pustaka Nusantara', 2024, 'Sejarah', 0, 0, 5),
(36, 'BK-206b03a0db6e11f1', 'Manajemen Proyek Jilid 054', 'Budi Lestari', 'Bintang Literasi', 2010, 'Sains', 0, 0, 3),
(37, 'BK-206b0523db6e11f1', 'Sastra Nusantara Jilid 064', 'Eko Saputra', 'Mitra Aksara', 2013, 'Sains', 0, 0, 4),
(38, 'BK-206b069adb6e11f1', 'Matematika Diskrit Jilid 074', 'Budi Wijaya', 'Bintang Literasi', 2010, 'Sastra', 0, 0, 3),
(39, 'BK-206b0808db6e11f1', 'Ekonomi Mikro Jilid 084', 'Citra Kusuma', 'Cahaya Ilmu', 2008, 'Ekonomi', 0, 0, 10),
(40, 'BK-206b0994db6e11f1', 'Fisika Modern Jilid 094', 'Dewi Pratama', 'Cahaya Ilmu', 2020, 'Sastra', 0, 0, 7),
(41, 'BK-206b0b35db6e11f1', 'Manajemen Proyek Jilid 005', 'Eko Kusuma', 'Tunas Bangsa', 2009, 'Sains', 0, 0, 5),
(42, 'BK-206b0c97db6e11f1', 'Jaringan Komputer Jilid 015', 'Joko Hidayat', 'Karya Cendekia', 2019, 'Sejarah', 0, 0, 2),
(43, 'BK-206b0dfadb6e11f1', 'Ekonomi Mikro Jilid 025', 'Citra Hidayat', 'Cahaya Ilmu', 2018, 'Ekonomi', 0, 0, 5),
(44, 'BK-206b0f53db6e11f1', 'Jaringan Komputer Jilid 035', 'Citra Santoso', 'Mitra Aksara', 2024, 'Sains', 0, 0, 8),
(45, 'BK-206b10b8db6e11f1', 'Ekonomi Mikro Jilid 045', 'Gilang Utami', 'Bintang Literasi', 2015, 'Sains', 0, 0, 3),
(46, 'BK-206b122adb6e11f1', 'Ekonomi Mikro Jilid 055', 'Budi Saputra', 'Bintang Literasi', 2000, 'Sastra', 0, 0, 9),
(47, 'BK-206b138adb6e11f1', 'Fisika Modern Jilid 065', 'Fitri Kusuma', 'Karya Cendekia', 2025, 'Sastra', 0, 0, 9),
(48, 'BK-206b14e9db6e11f1', 'Matematika Diskrit Jilid 075', 'Joko Pratama', 'Karya Cendekia', 2011, 'Ekonomi', 0, 0, 6),
(49, 'BK-206b1645db6e11f1', 'Sejarah Indonesia Jilid 085', 'Fitri Utami', 'Pustaka Nusantara', 2020, 'Ekonomi', 0, 0, 10),
(50, 'BK-206b1795db6e11f1', 'Pemrograman Dasar Jilid 095', 'Eko Pratama', 'Tunas Bangsa', 2008, 'Ekonomi', 0, 0, 7),
(51, 'BK-206b1914db6e11f1', 'Basis Data Jilid 006', 'Citra Kusuma', 'Mitra Aksara', 2012, 'Ekonomi', 0, 0, 3),
(52, 'BK-206b1a7fdb6e11f1', 'Basis Data Jilid 016', 'Andi Saputra', 'Cahaya Ilmu', 2004, 'Ekonomi', 0, 0, 2),
(53, 'BK-206b1bf6db6e11f1', 'Fisika Modern Jilid 026', 'Indra Permata', 'Tunas Bangsa', 2003, 'Ekonomi', 0, 0, 3),
(54, 'BK-206b1d59db6e11f1', 'Basis Data Jilid 036', 'Dewi Wijaya', 'Karya Cendekia', 2015, 'Sejarah', 0, 0, 8),
(55, 'BK-206b1eb7db6e11f1', 'Fisika Modern Jilid 046', 'Joko Hidayat', 'Mitra Aksara', 2007, 'Sains', 0, 0, 6),
(56, 'BK-206b200adb6e11f1', 'Manajemen Proyek Jilid 056', 'Fitri Lestari', 'Mitra Aksara', 2017, 'Ekonomi', 0, 0, 8),
(57, 'BK-206b2165db6e11f1', 'Fisika Modern Jilid 066', 'Budi Utami', 'Mitra Aksara', 2014, 'Sejarah', 0, 0, 2),
(58, 'BK-206b22badb6e11f1', 'Manajemen Proyek Jilid 076', 'Andi Utami', 'Tunas Bangsa', 2022, 'Sejarah', 0, 0, 2),
(59, 'BK-206b240edb6e11f1', 'Jaringan Komputer Jilid 086', 'Indra Utami', 'Cahaya Ilmu', 2013, 'Teknologi', 0, 0, 3),
(60, 'BK-206b256adb6e11f1', 'Fisika Modern Jilid 096', 'Dewi Pratama', 'Pustaka Nusantara', 2010, 'Sejarah', 0, 0, 3),
(61, 'BK-206b26e4db6e11f1', 'Fisika Modern Jilid 007', 'Joko Setiawan', 'Karya Cendekia', 2022, 'Teknologi', 0, 0, 9),
(62, 'BK-206b285adb6e11f1', 'Sastra Nusantara Jilid 017', 'Eko Setiawan', 'Bintang Literasi', 2021, 'Sastra', 0, 0, 9),
(63, 'BK-206b29b6db6e11f1', 'Fisika Modern Jilid 027', 'Hana Setiawan', 'Mitra Aksara', 2009, 'Sastra', 0, 0, 4),
(64, 'BK-206b2b08db6e11f1', 'Manajemen Proyek Jilid 037', 'Eko Hidayat', 'Tunas Bangsa', 2024, 'Ekonomi', 0, 0, 8),
(65, 'BK-206b2c9fdb6e11f1', 'Kecerdasan Buatan Jilid 047', 'Fitri Pratama', 'Bintang Literasi', 2017, 'Sastra', 0, 0, 9),
(66, 'BK-206b2df5db6e11f1', 'Ekonomi Mikro Jilid 057', 'Andi Hidayat', 'Tunas Bangsa', 2022, 'Sejarah', 0, 0, 9),
(67, 'BK-206b2f4fdb6e11f1', 'Jaringan Komputer Jilid 067', 'Fitri Hidayat', 'Tunas Bangsa', 2022, 'Sejarah', 0, 0, 7),
(68, 'BK-206b30a9db6e11f1', 'Pemrograman Dasar Jilid 077', 'Dewi Permata', 'Tunas Bangsa', 2019, 'Teknologi', 0, 0, 2),
(69, 'BK-206b3203db6e11f1', 'Kecerdasan Buatan Jilid 087', 'Fitri Pratama', 'Bintang Literasi', 2013, 'Ekonomi', 0, 0, 3),
(70, 'BK-206b335edb6e11f1', 'Kecerdasan Buatan Jilid 097', 'Eko Santoso', 'Pustaka Nusantara', 2013, 'Sejarah', 0, 0, 8),
(71, 'BK-206b34d1db6e11f1', 'Ekonomi Mikro Jilid 008', 'Hana Pratama', 'Karya Cendekia', 2022, 'Teknologi', 0, 0, 6),
(72, 'BK-206b3630db6e11f1', 'Sejarah Indonesia Jilid 018', 'Citra Saputra', 'Tunas Bangsa', 2015, 'Ekonomi', 0, 0, 8),
(73, 'BK-206b378bdb6e11f1', 'Basis Data Jilid 028', 'Eko Setiawan', 'Mitra Aksara', 2021, 'Teknologi', 0, 0, 5),
(74, 'BK-206b38d7db6e11f1', 'Jaringan Komputer Jilid 038', 'Dewi Kusuma', 'Bintang Literasi', 2013, 'Teknologi', 0, 0, 10),
(75, 'BK-206b3a28db6e11f1', 'Fisika Modern Jilid 048', 'Andi Kusuma', 'Tunas Bangsa', 2018, 'Sejarah', 0, 0, 5),
(76, 'BK-206b3b70db6e11f1', 'Sastra Nusantara Jilid 058', 'Hana Santoso', 'Karya Cendekia', 2022, 'Ekonomi', 0, 0, 7),
(77, 'BK-206b3cd7db6e11f1', 'Sejarah Indonesia Jilid 068', 'Citra Setiawan', 'Tunas Bangsa', 2016, 'Sastra', 0, 0, 10),
(78, 'BK-206b3e2fdb6e11f1', 'Pemrograman Dasar Jilid 078', 'Dewi Santoso', 'Cahaya Ilmu', 2002, 'Sejarah', 0, 0, 2),
(79, 'BK-206b3f88db6e11f1', 'Sejarah Indonesia Jilid 088', 'Hana Wijaya', 'Karya Cendekia', 2021, 'Sejarah', 0, 0, 6),
(80, 'BK-206b40d6db6e11f1', 'Kecerdasan Buatan Jilid 098', 'Citra Permata', 'Tunas Bangsa', 2001, 'Sastra', 0, 0, 5),
(81, 'BK-206b4244db6e11f1', 'Ekonomi Mikro Jilid 009', 'Dewi Pratama', 'Mitra Aksara', 2025, 'Sastra', 0, 0, 9),
(82, 'BK-206b43a2db6e11f1', 'Sejarah Indonesia Jilid 019', 'Budi Pratama', 'Bintang Literasi', 2020, 'Teknologi', 0, 0, 7),
(83, 'BK-206b44fadb6e11f1', 'Ekonomi Mikro Jilid 029', 'Joko Pratama', 'Bintang Literasi', 2009, 'Sains', 0, 0, 10),
(84, 'BK-206b4645db6e11f1', 'Basis Data Jilid 039', 'Budi Setiawan', 'Cahaya Ilmu', 2015, 'Sains', 0, 0, 5),
(85, 'BK-206b47a8db6e11f1', 'Pemrograman Dasar Jilid 049', 'Andi Saputra', 'Mitra Aksara', 2001, 'Sejarah', 0, 0, 8),
(86, 'BK-206b48f4db6e11f1', 'Jaringan Komputer Jilid 059', 'Dewi Kusuma', 'Mitra Aksara', 2019, 'Sejarah', 0, 0, 3),
(87, 'BK-206b4a50db6e11f1', 'Fisika Modern Jilid 069', 'Hana Pratama', 'Karya Cendekia', 2000, 'Sejarah', 0, 0, 2),
(88, 'BK-206b4b9bdb6e11f1', 'Matematika Diskrit Jilid 079', 'Joko Kusuma', 'Pustaka Nusantara', 2019, 'Sastra', 0, 0, 2),
(89, 'BK-206b4e87db6e11f1', 'Kecerdasan Buatan Jilid 089', 'Eko Wijaya', 'Bintang Literasi', 2013, 'Teknologi', 0, 0, 7),
(90, 'BK-206b50d8db6e11f1', 'Sastra Nusantara Jilid 099', 'Citra Utami', 'Cahaya Ilmu', 2001, 'Sastra', 0, 0, 10),
(91, 'BK-206b5283db6e11f1', 'Sejarah Indonesia Jilid 010', 'Indra Saputra', 'Cahaya Ilmu', 2015, 'Sains', 0, 0, 3),
(92, 'BK-206b53f4db6e11f1', 'Fisika Modern Jilid 020', 'Hana Setiawan', 'Bintang Literasi', 2016, 'Sejarah', 0, 0, 4),
(93, 'BK-206b555adb6e11f1', 'Sejarah Indonesia Jilid 030', 'Andi Pratama', 'Cahaya Ilmu', 2006, 'Sains', 0, 0, 3),
(94, 'BK-206b56a8db6e11f1', 'Ekonomi Mikro Jilid 040', 'Eko Permata', 'Bintang Literasi', 2001, 'Sastra', 0, 0, 9),
(95, 'BK-206b57f2db6e11f1', 'Jaringan Komputer Jilid 050', 'Gilang Santoso', 'Mitra Aksara', 2001, 'Sejarah', 0, 0, 7),
(96, 'BK-206b5944db6e11f1', 'Kecerdasan Buatan Jilid 060', 'Gilang Kusuma', 'Pustaka Nusantara', 2023, 'Ekonomi', 0, 0, 2),
(97, 'BK-206b5aa1db6e11f1', 'Ekonomi Mikro Jilid 070', 'Fitri Pratama', 'Karya Cendekia', 2021, 'Sejarah', 0, 0, 7),
(98, 'BK-206b5c18db6e11f1', 'Sejarah Indonesia Jilid 080', 'Joko Santoso', 'Mitra Aksara', 2003, 'Teknologi', 0, 0, 5),
(99, 'BK-206b5d6bdb6e11f1', 'Sastra Nusantara Jilid 090', 'Citra Setiawan', 'Pustaka Nusantara', 2019, 'Sains', 0, 0, 7),
(100, 'BK-206b5eb9db6e11f1', 'Pemrograman Dasar Jilid 100', 'Eko Saputra', 'Mitra Aksara', 2013, 'Sains', 0, 0, 4);

-- --------------------------------------------------------

--
-- Table structure for table `mutasi_stok_buku`
--

CREATE TABLE `mutasi_stok_buku` (
  `id_mutasi` bigint(20) UNSIGNED NOT NULL,
  `tanggal` datetime NOT NULL DEFAULT current_timestamp(),
  `id_buku` bigint(20) UNSIGNED NOT NULL,
  `jenis` enum('PENGADAAN','PINJAM','KEMBALI') NOT NULL,
  `jumlah` int(11) NOT NULL,
  `stok_sebelum` int(11) NOT NULL,
  `stok_sesudah` int(11) NOT NULL,
  `id_pengadaan` bigint(20) UNSIGNED DEFAULT NULL,
  `id_peminjaman` bigint(20) UNSIGNED DEFAULT NULL
) ;

--
-- Dumping data for table `mutasi_stok_buku`
--

INSERT INTO `mutasi_stok_buku` (`id_mutasi`, `tanggal`, `id_buku`, `jenis`, `jumlah`, `stok_sebelum`, `stok_sesudah`, `id_pengadaan`, `id_peminjaman`) VALUES
(1, '2026-11-08 19:15:48', 2, 'PENGADAAN', 10, 0, 10, 1, NULL),
(2, '2026-11-08 19:15:50', 3, 'PENGADAAN', 10, 0, 10, 2, NULL),
(3, '2026-11-08 19:15:50', 3, 'PINJAM', 1, 10, 9, NULL, 1),
(4, '2026-11-08 19:15:51', 3, 'KEMBALI', 1, 9, 10, NULL, 1);

-- --------------------------------------------------------

--
-- Table structure for table `pemasok`
--

CREATE TABLE `pemasok` (
  `id_pemasok` bigint(20) UNSIGNED NOT NULL,
  `nama_pemasok` varchar(100) NOT NULL,
  `telepon` varchar(25) DEFAULT NULL,
  `alamat` varchar(255) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

--
-- Dumping data for table `pemasok`
--

INSERT INTO `pemasok` (`id_pemasok`, `nama_pemasok`, `telepon`, `alamat`) VALUES
(1, 'PT Sumber Distribusi 001', '084841333846', 'Jl. Percetakan No. 172, Bekasi'),
(2, 'UD Cahaya Utama 011', '083525280545', 'Jl. Industri No. 81, Bogor'),
(3, 'CV Sumber Utama 021', '089795904559', 'Jl. Pelabuhan No. 72, Medan'),
(4, 'UD Prima Jaya 031', '087393171375', 'Jl. Gatot Subroto No. 124, Bogor'),
(5, 'PT Sumber Literasi 041', '086908842834', 'Jl. Ahmad Yani No. 56, Bogor'),
(6, 'PT Sentosa Buku 051', '087095519767', 'Jl. Pelabuhan No. 14, Jakarta'),
(7, 'UD Surya Distribusi 061', '083535684452', 'Jl. Pelabuhan No. 37, Bekasi'),
(8, 'PT Sentosa Cendekia 071', '083969974623', 'Jl. Gatot Subroto No. 140, Bandung'),
(9, 'CV Tunas Buku 081', '087622928263', 'Jl. Gatot Subroto No. 68, Bekasi'),
(10, 'CV Cahaya Utama 091', '081729445300', 'Jl. Pelabuhan No. 105, Semarang'),
(11, 'CV Sentosa Nusantara 002', '081167544425', 'Jl. Ahmad Yani No. 160, Medan'),
(12, 'PT Sentosa Buku 012', '087511388228', 'Jl. Sudirman No. 124, Semarang'),
(13, 'UD Karya Aksara 022', '085043646586', 'Jl. Gatot Subroto No. 7, Jakarta'),
(14, 'PT Cahaya Pustaka 032', '089371698414', 'Jl. Sudirman No. 167, Bekasi'),
(15, 'CV Berkah Aksara 042', '083777838473', 'Jl. Niaga No. 104, Bandung'),
(16, 'CV Karya Distribusi 052', '087982817979', 'Jl. Ahmad Yani No. 136, Malang'),
(17, 'UD Surya Nusantara 062', '088719907494', 'Jl. Sudirman No. 37, Surabaya'),
(18, 'CV Surya Nusantara 072', '088658947300', 'Jl. Sudirman No. 44, Semarang'),
(19, 'PT Cahaya Jaya 082', '082126075739', 'Jl. Niaga No. 68, Bandung'),
(20, 'CV Cahaya Literasi 092', '085388030284', 'Jl. Raya No. 29, Tangerang'),
(21, 'UD Berkah Distribusi 003', '080446994621', 'Jl. Veteran No. 103, Bogor'),
(22, 'CV Prima Pustaka 013', '081573633431', 'Jl. Ahmad Yani No. 128, Bogor'),
(23, 'CV Mitra Nusantara 023', '080491342181', 'Jl. Pelabuhan No. 57, Malang'),
(24, 'UD Bintang Utama 033', '084569677584', 'Jl. Diponegoro No. 18, Semarang'),
(25, 'CV Sentosa Aksara 043', '080488809925', 'Jl. Raya No. 129, Bandung'),
(26, 'UD Cahaya Jaya 053', '083077845166', 'Jl. Pelabuhan No. 55, Jakarta'),
(27, 'CV Bintang Pustaka 063', '081542684884', 'Jl. Diponegoro No. 122, Bandung'),
(28, 'PT Berkah Distribusi 073', '081771106460', 'Jl. Sudirman No. 2, Bekasi'),
(29, 'CV Cahaya Literasi 083', '086217790875', 'Jl. Diponegoro No. 68, Bogor'),
(30, 'UD Tunas Pustaka 093', '083377752847', 'Jl. Gatot Subroto No. 138, Surabaya'),
(31, 'UD Cahaya Jaya 004', '081240572008', 'Jl. Gatot Subroto No. 103, Surabaya'),
(32, 'CV Cahaya Nusantara 014', '086680934994', 'Jl. Sudirman No. 102, Jakarta'),
(33, 'CV Sumber Cendekia 024', '089806752921', 'Jl. Sudirman No. 8, Semarang'),
(34, 'UD Mitra Literasi 034', '082191417750', 'Jl. Gatot Subroto No. 170, Bandung'),
(35, 'PT Cahaya Cendekia 044', '089300747149', 'Jl. Pelabuhan No. 52, Jakarta'),
(36, 'CV Surya Buku 054', '084278027922', 'Jl. Niaga No. 78, Bekasi'),
(37, 'CV Mitra Literasi 064', '080826117490', 'Jl. Industri No. 31, Bekasi'),
(38, 'PT Sumber Buku 074', '081098725023', 'Jl. Raya No. 52, Semarang'),
(39, 'UD Cahaya Buku 084', '083975542256', 'Jl. Gatot Subroto No. 112, Bekasi'),
(40, 'UD Cahaya Distribusi 094', '089277408457', 'Jl. Percetakan No. 90, Medan'),
(41, 'PT Berkah Utama 005', '085134739517', 'Jl. Veteran No. 78, Malang'),
(42, 'UD Karya Buku 015', '084377944063', 'Jl. Veteran No. 108, Bogor'),
(43, 'PT Bintang Nusantara 025', '080095055522', 'Jl. Niaga No. 135, Malang'),
(44, 'UD Karya Aksara 035', '080935093426', 'Jl. Ahmad Yani No. 164, Tangerang'),
(45, 'CV Prima Literasi 045', '084847290948', 'Jl. Veteran No. 78, Jakarta'),
(46, 'UD Tunas Utama 055', '080237754117', 'Jl. Sudirman No. 142, Solo'),
(47, 'PT Cahaya Aksara 065', '080858604070', 'Jl. Gatot Subroto No. 79, Bogor'),
(48, 'UD Berkah Buku 075', '084223611181', 'Jl. Industri No. 185, Bekasi'),
(49, 'UD Berkah Utama 085', '087943936295', 'Jl. Percetakan No. 9, Semarang'),
(50, 'UD Berkah Cendekia 095', '082150620345', 'Jl. Ahmad Yani No. 100, Jakarta'),
(51, 'CV Karya Distribusi 006', '089307565325', 'Jl. Percetakan No. 106, Solo'),
(52, 'CV Karya Pustaka 016', '089672229792', 'Jl. Diponegoro No. 86, Bandung'),
(53, 'CV Surya Jaya 026', '084596840520', 'Jl. Pelabuhan No. 137, Bandung'),
(54, 'UD Prima Nusantara 036', '083571561894', 'Jl. Veteran No. 118, Bandung'),
(55, 'UD Prima Aksara 046', '088215042667', 'Jl. Pelabuhan No. 150, Semarang'),
(56, 'UD Karya Distribusi 056', '080741895754', 'Jl. Industri No. 177, Semarang'),
(57, 'PT Cahaya Jaya 066', '081172984029', 'Jl. Diponegoro No. 161, Bandung'),
(58, 'PT Tunas Literasi 076', '085810624887', 'Jl. Raya No. 12, Bandung'),
(59, 'UD Surya Literasi 086', '083804213808', 'Jl. Raya No. 83, Bandung'),
(60, 'CV Karya Utama 096', '086229134990', 'Jl. Pelabuhan No. 53, Jakarta'),
(61, 'CV Tunas Niaga 007', '086723024925', 'Jl. Diponegoro No. 34, Malang'),
(62, 'PT Sumber Utama 017', '089085097423', 'Jl. Industri No. 126, Malang'),
(63, 'UD Tunas Distribusi 027', '085337364231', 'Jl. Raya No. 28, Tangerang'),
(64, 'UD Berkah Nusantara 037', '087629995930', 'Jl. Industri No. 164, Jakarta'),
(65, 'UD Prima Literasi 047', '084231029873', 'Jl. Diponegoro No. 181, Tangerang'),
(66, 'PT Sentosa Literasi 057', '081477326789', 'Jl. Raya No. 83, Malang'),
(67, 'CV Tunas Literasi 067', '085153369219', 'Jl. Niaga No. 25, Surabaya'),
(68, 'UD Tunas Jaya 077', '081840560838', 'Jl. Ahmad Yani No. 169, Bekasi'),
(69, 'PT Bintang Jaya 087', '086102930387', 'Jl. Industri No. 38, Malang'),
(70, 'PT Tunas Pustaka 097', '085215398534', 'Jl. Sudirman No. 62, Solo'),
(71, 'PT Berkah Distribusi 008', '089355943574', 'Jl. Sudirman No. 155, Semarang'),
(72, 'PT Surya Jaya 018', '087970437321', 'Jl. Veteran No. 109, Bogor'),
(73, 'PT Prima Jaya 028', '081350192382', 'Jl. Diponegoro No. 164, Bandung'),
(74, 'CV Cahaya Niaga 038', '085664296053', 'Jl. Raya No. 180, Bekasi'),
(75, 'UD Berkah Pustaka 048', '080740707405', 'Jl. Percetakan No. 20, Bogor'),
(76, 'PT Bintang Literasi 058', '087207961322', 'Jl. Percetakan No. 31, Malang'),
(77, 'CV Mitra Niaga 068', '083464520586', 'Jl. Industri No. 21, Medan'),
(78, 'UD Sentosa Utama 078', '084930913136', 'Jl. Industri No. 127, Jakarta'),
(79, 'CV Prima Cendekia 088', '081684383472', 'Jl. Raya No. 89, Jakarta'),
(80, 'UD Cahaya Nusantara 098', '088191396946', 'Jl. Percetakan No. 125, Medan'),
(81, 'CV Tunas Aksara 009', '082354683598', 'Jl. Raya No. 33, Tangerang'),
(82, 'UD Surya Literasi 019', '080058264043', 'Jl. Sudirman No. 167, Medan'),
(83, 'UD Karya Utama 029', '081214389289', 'Jl. Niaga No. 99, Malang'),
(84, 'PT Berkah Utama 039', '081483818321', 'Jl. Raya No. 34, Solo'),
(85, 'UD Tunas Buku 049', '089797622849', 'Jl. Gatot Subroto No. 11, Solo'),
(86, 'PT Mitra Aksara 059', '088988967890', 'Jl. Gatot Subroto No. 167, Jakarta'),
(87, 'UD Surya Jaya 069', '086374805882', 'Jl. Niaga No. 173, Solo'),
(88, 'CV Tunas Distribusi 079', '085209575290', 'Jl. Raya No. 38, Solo'),
(89, 'UD Tunas Nusantara 089', '085760573815', 'Jl. Industri No. 104, Medan'),
(90, 'UD Mitra Cendekia 099', '089134585605', 'Jl. Percetakan No. 86, Medan'),
(91, 'UD Sumber Jaya 010', '081492733267', 'Jl. Gatot Subroto No. 72, Bekasi'),
(92, 'CV Tunas Aksara 020', '081750872630', 'Jl. Industri No. 167, Malang'),
(93, 'PT Prima Pustaka 030', '082977236046', 'Jl. Sudirman No. 188, Malang'),
(94, 'PT Tunas Literasi 040', '084279524594', 'Jl. Ahmad Yani No. 164, Tangerang'),
(95, 'CV Prima Buku 050', '081211546986', 'Jl. Pelabuhan No. 131, Jakarta'),
(96, 'PT Prima Buku 060', '081977898573', 'Jl. Gatot Subroto No. 24, Semarang'),
(97, 'CV Sumber Literasi 070', '086875008695', 'Jl. Ahmad Yani No. 33, Surabaya'),
(98, 'UD Tunas Nusantara 080', '086455973681', 'Jl. Percetakan No. 110, Solo'),
(99, 'CV Surya Utama 090', '084725075005', 'Jl. Veteran No. 34, Jakarta'),
(100, 'UD Surya Nusantara 100', '088966297608', 'Jl. Gatot Subroto No. 188, Bekasi');

-- --------------------------------------------------------

--
-- Table structure for table `peminjaman`
--

CREATE TABLE `peminjaman` (
  `id_peminjaman` bigint(20) UNSIGNED NOT NULL,
  `tanggal_pinjam` datetime NOT NULL DEFAULT current_timestamp(),
  `tanggal_jatuh_tempo` datetime NOT NULL,
  `tanggal_kembali` datetime DEFAULT NULL,
  `id_anggota` bigint(20) UNSIGNED NOT NULL,
  `id_buku` bigint(20) UNSIGNED NOT NULL,
  `status` enum('DIPINJAM','DIKEMBALIKAN') NOT NULL DEFAULT 'DIPINJAM',
  `denda` decimal(15,2) NOT NULL DEFAULT 0.00
) ;

--
-- Dumping data for table `peminjaman`
--

INSERT INTO `peminjaman` (`id_peminjaman`, `tanggal_pinjam`, `tanggal_jatuh_tempo`, `tanggal_kembali`, `id_anggota`, `id_buku`, `status`, `denda`) VALUES
(1, '2026-11-08 19:15:50', '2026-11-15 19:15:50', '2026-11-08 19:15:51', 5, 3, 'DIKEMBALIKAN', 0.00);

-- --------------------------------------------------------

--
-- Table structure for table `pengadaan`
--

CREATE TABLE `pengadaan` (
  `id_pengadaan` bigint(20) UNSIGNED NOT NULL,
  `tanggal` datetime NOT NULL DEFAULT current_timestamp(),
  `id_pemasok` bigint(20) UNSIGNED NOT NULL,
  `id_buku` bigint(20) UNSIGNED NOT NULL,
  `jumlah` int(11) NOT NULL,
  `harga_beli` decimal(15,2) NOT NULL,
  `total` decimal(25,2) GENERATED ALWAYS AS (`jumlah` * `harga_beli`) STORED
) ;

--
-- Dumping data for table `pengadaan`
--

INSERT INTO `pengadaan` (`id_pengadaan`, `tanggal`, `id_pemasok`, `id_buku`, `jumlah`, `harga_beli`) VALUES
(1, '2026-11-08 19:15:48', 2, 2, 10, 85000.00),
(2, '2026-11-08 19:15:50', 2, 3, 10, 85000.00);

--
-- Triggers `pengadaan`
--
DELIMITER $$
CREATE TRIGGER `trg_pengadaan_kurangi_stok` BEFORE DELETE ON `pengadaan` FOR EACH ROW BEGIN
    IF OLD.jumlah <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Jumlah pengadaan tidak valid';
    END IF;

    -- Kurangi stok hanya jika saldo masih mencukupi
    UPDATE buku
    SET stok_total    = stok_total    - OLD.jumlah,
        stok_tersedia = stok_tersedia - OLD.jumlah
    WHERE id_buku = OLD.id_buku
      AND stok_tersedia >= OLD.jumlah;

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Pengadaan tidak dapat dihapus karena stok tidak cukup';
    END IF;

    -- Hapus mutasi pengadaan milik pengadaan ini
    DELETE FROM mutasi_stok_buku
    WHERE id_pengadaan = OLD.id_pengadaan
      AND id_buku = OLD.id_buku
      AND jenis = 'PENGADAAN'
      AND jumlah = OLD.jumlah;

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Mutasi pengadaan yang sesuai tidak ditemukan';
    END IF;
END
$$
DELIMITER ;
DELIMITER $$
CREATE TRIGGER `trg_pengadaan_tambah_stok` AFTER INSERT ON `pengadaan` FOR EACH ROW BEGIN
    DECLARE v_stok_sesudah INT;

    IF NEW.jumlah <= 0 OR NEW.harga_beli <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Jumlah dan harga beli harus lebih dari nol';
    END IF;

    UPDATE buku
    SET stok_total    = stok_total    + NEW.jumlah,
        stok_tersedia = stok_tersedia + NEW.jumlah
    WHERE id_buku = NEW.id_buku;

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku tidak ditemukan';
    END IF;

    SELECT stok_tersedia
    INTO v_stok_sesudah
    FROM buku
    WHERE id_buku = NEW.id_buku;

    INSERT INTO mutasi_stok_buku
        (id_buku, jenis, jumlah, stok_sebelum, stok_sesudah, id_pengadaan)
    VALUES
        (NEW.id_buku, 'PENGADAAN', NEW.jumlah,
         v_stok_sesudah - NEW.jumlah, v_stok_sesudah, NEW.id_pengadaan);
END
$$
DELIMITER ;
DELIMITER $$
CREATE TRIGGER `trg_pengadaan_ubah_stok` AFTER UPDATE ON `pengadaan` FOR EACH ROW BEGIN
    DECLARE v_selisih INT DEFAULT 0;
    DECLARE v_stok_tersedia INT;

    IF NEW.id_buku <> OLD.id_buku THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku pada pengadaan tidak boleh diubah; hapus lalu buat pengadaan baru';
    END IF;

    IF NEW.jumlah <> OLD.jumlah THEN
        SET v_selisih = NEW.jumlah - OLD.jumlah;

        -- Baca sekaligus kunci baris buku
        SELECT stok_tersedia
        INTO v_stok_tersedia
        FROM buku
        WHERE id_buku = NEW.id_buku
        FOR UPDATE;

        IF v_stok_tersedia IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Buku tidak ditemukan';
        END IF;

        IF v_stok_tersedia + v_selisih < 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Stok tersedia tidak cukup untuk mengurangi jumlah: sebagian buku sedang dipinjam';
        END IF;

        UPDATE buku
        SET stok_total    = stok_total    + v_selisih,
            stok_tersedia = stok_tersedia + v_selisih
        WHERE id_buku = NEW.id_buku;

        UPDATE mutasi_stok_buku
        SET jumlah       = NEW.jumlah,
            stok_sesudah = stok_sebelum + NEW.jumlah
        WHERE id_pengadaan = NEW.id_pengadaan;
    END IF;
END
$$
DELIMITER ;

--
-- Indexes for dumped tables
--

--
-- Indexes for table `anggota`
--
ALTER TABLE `anggota`
  ADD PRIMARY KEY (`id_anggota`);

--
-- Indexes for table `buku`
--
ALTER TABLE `buku`
  ADD PRIMARY KEY (`id_buku`),
  ADD UNIQUE KEY `uq_buku_kode` (`kode_buku`);

--
-- Indexes for table `mutasi_stok_buku`
--
ALTER TABLE `mutasi_stok_buku`
  ADD PRIMARY KEY (`id_mutasi`),
  ADD UNIQUE KEY `uq_mutasi_pengadaan` (`id_pengadaan`),
  ADD UNIQUE KEY `uq_mutasi_peminjaman_jenis` (`id_peminjaman`,`jenis`),
  ADD KEY `idx_mutasi_buku_tanggal` (`id_buku`,`tanggal`);

--
-- Indexes for table `pemasok`
--
ALTER TABLE `pemasok`
  ADD PRIMARY KEY (`id_pemasok`);

--
-- Indexes for table `peminjaman`
--
ALTER TABLE `peminjaman`
  ADD PRIMARY KEY (`id_peminjaman`),
  ADD KEY `fk_peminjaman_buku` (`id_buku`),
  ADD KEY `idx_peminjaman_tanggal` (`tanggal_pinjam`),
  ADD KEY `idx_peminjaman_anggota_status` (`id_anggota`,`status`);

--
-- Indexes for table `pengadaan`
--
ALTER TABLE `pengadaan`
  ADD PRIMARY KEY (`id_pengadaan`),
  ADD KEY `fk_pengadaan_pemasok` (`id_pemasok`),
  ADD KEY `fk_pengadaan_buku` (`id_buku`),
  ADD KEY `idx_pengadaan_tanggal` (`tanggal`);

--
-- AUTO_INCREMENT for dumped tables
--

--
-- AUTO_INCREMENT for table `anggota`
--
ALTER TABLE `anggota`
  MODIFY `id_anggota` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=101;

--
-- AUTO_INCREMENT for table `buku`
--
ALTER TABLE `buku`
  MODIFY `id_buku` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `mutasi_stok_buku`
--
ALTER TABLE `mutasi_stok_buku`
  MODIFY `id_mutasi` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `pemasok`
--
ALTER TABLE `pemasok`
  MODIFY `id_pemasok` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=101;

--
-- AUTO_INCREMENT for table `peminjaman`
--
ALTER TABLE `peminjaman`
  MODIFY `id_peminjaman` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `pengadaan`
--
ALTER TABLE `pengadaan`
  MODIFY `id_pengadaan` bigint(20) UNSIGNED NOT NULL AUTO_INCREMENT;

--
-- Constraints for dumped tables
--

--
-- Constraints for table `mutasi_stok_buku`
--
ALTER TABLE `mutasi_stok_buku`
  ADD CONSTRAINT `fk_mutasi_buku` FOREIGN KEY (`id_buku`) REFERENCES `buku` (`id_buku`),
  ADD CONSTRAINT `fk_mutasi_peminjaman` FOREIGN KEY (`id_peminjaman`) REFERENCES `peminjaman` (`id_peminjaman`),
  ADD CONSTRAINT `fk_mutasi_pengadaan` FOREIGN KEY (`id_pengadaan`) REFERENCES `pengadaan` (`id_pengadaan`);

--
-- Constraints for table `peminjaman`
--
ALTER TABLE `peminjaman`
  ADD CONSTRAINT `fk_peminjaman_anggota` FOREIGN KEY (`id_anggota`) REFERENCES `anggota` (`id_anggota`),
  ADD CONSTRAINT `fk_peminjaman_buku` FOREIGN KEY (`id_buku`) REFERENCES `buku` (`id_buku`);

--
-- Constraints for table `pengadaan`
--
ALTER TABLE `pengadaan`
  ADD CONSTRAINT `fk_pengadaan_buku` FOREIGN KEY (`id_buku`) REFERENCES `buku` (`id_buku`),
  ADD CONSTRAINT `fk_pengadaan_pemasok` FOREIGN KEY (`id_pemasok`) REFERENCES `pemasok` (`id_pemasok`);
COMMIT;

/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
