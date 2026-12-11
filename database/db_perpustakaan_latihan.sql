-- phpMyAdmin SQL Dump
-- version 5.2.3
-- https://www.phpmyadmin.net/
--
-- Host: localhost
-- Generation Time: Dec 11, 2026 at 02:46 PM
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
CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_kembalikan_buku` (IN `p_id_peminjaman` BIGINT)   BEGIN
    DECLARE v_id_buku BIGINT DEFAULT NULL;
    DECLARE v_status VARCHAR(15) DEFAULT NULL;
    DECLARE v_jatuh_tempo DATETIME;
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_sekarang DATETIME DEFAULT CURRENT_TIMESTAMP;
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
    SELECT id_buku, status, tanggal_jatuh_tempo
    INTO v_id_buku, v_status, v_jatuh_tempo
    FROM peminjaman
    WHERE id_peminjaman = p_id_peminjaman
    FOR UPDATE;

    IF v_id_buku IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Data peminjaman tidak ditemukan';
    END IF;

    IF v_status = 'DIKEMBALIKAN' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku sudah dikembalikan sebelumnya';
    END IF;

    -- Kunci stok buku.
    SELECT stok_tersedia INTO v_stok_awal
    FROM buku
    WHERE id_buku = v_id_buku
    FOR UPDATE;

    SET v_hari_terlambat = GREATEST(0, DATEDIFF(DATE(v_sekarang), DATE(v_jatuh_tempo)));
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

CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_pinjam_buku` (IN `p_id_anggota` BIGINT, IN `p_id_buku` BIGINT, IN `p_lama_hari` INT)   BEGIN
    DECLARE v_status_anggota VARCHAR(10) DEFAULT NULL;
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_pinjaman_aktif INT DEFAULT 0;
    DECLARE v_maks_pinjam INT DEFAULT 3;
    DECLARE v_id_peminjaman BIGINT;
    DECLARE v_sekarang DATETIME DEFAULT CURRENT_TIMESTAMP;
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

    -- Kunci baris anggota agar pengecekan batas pinjam tidak race condition.
    SELECT status INTO v_status_anggota
    FROM anggota
    WHERE id_anggota = p_id_anggota
    FOR UPDATE;

    IF v_status_anggota IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Anggota tidak ditemukan';
    END IF;

    IF v_status_anggota <> 'AKTIF' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Anggota tidak aktif';
    END IF;

    SELECT COUNT(*) INTO v_pinjaman_aktif
    FROM peminjaman
    WHERE id_anggota = p_id_anggota
      AND status = 'DIPINJAM';

    IF v_pinjaman_aktif >= v_maks_pinjam THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Batas maksimal 3 buku sedang dipinjam telah tercapai';
    END IF;

    -- Baca sekaligus kunci stok buku.
    SELECT stok_tersedia INTO v_stok_awal
    FROM buku
    WHERE id_buku = p_id_buku
    FOR UPDATE;

    IF v_stok_awal IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Buku tidak ditemukan';
    END IF;

    IF v_stok_awal < 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Stok buku tidak tersedia';
    END IF;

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

CREATE DEFINER=`root`@`localhost` PROCEDURE `sp_tambah_stok_pengadaan` (IN `p_id_pemasok` BIGINT, IN `p_id_buku` BIGINT, IN `p_jumlah` INT, IN `p_harga_beli` DECIMAL(15,2))   BEGIN
    DECLARE v_stok_awal INT DEFAULT NULL;
    DECLARE v_id_pengadaan BIGINT;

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

    -- Baca sekaligus kunci stok buku.
    SELECT stok_tersedia INTO v_stok_awal
    FROM buku
    WHERE id_buku = p_id_buku
    FOR UPDATE;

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
  `id_anggota` bigint(20) NOT NULL,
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
(1, 'Citra Kusuma 001', '088019392618', 'Jl. Diponegoro No. 53, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(2, 'Indra Permata 002', '080835770006', 'Jl. Diponegoro No. 53, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(3, 'Citra Lestari 003', '087660965758', 'Jl. Diponegoro No. 121, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(4, 'Fitri Kusuma 004', '087214098085', 'Jl. Cendana No. 85, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(5, 'Eko Hidayat 005', '085824140492', 'Jl. Flamboyan No. 126, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(6, 'Hana Santoso 006', '080919787856', 'Jl. Mawar No. 46, Tangerang', '2026-12-02 15:23:23', 'AKTIF'),
(7, 'Fitri Saputra 007', '081177045312', 'Jl. Mawar No. 83, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(8, 'Hana Pratama 008', '089005933989', 'Jl. Anggrek No. 39, Tangerang', '2026-12-02 15:23:23', 'AKTIF'),
(9, 'Fitri Saputra 009', '083592792035', 'Jl. Kenanga No. 11, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(10, 'Hana Setiawan 010', '084534105578', 'Jl. Flamboyan No. 6, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(11, 'Eko Setiawan 011', '084290335946', 'Jl. Anggrek No. 105, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(12, 'Andi Hidayat 012', '081110672625', 'Jl. Diponegoro No. 49, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(13, 'Gilang Hidayat 013', '080675304756', 'Jl. Diponegoro No. 95, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(14, 'Dewi Saputra 014', '085805364610', 'Jl. Cendana No. 160, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(15, 'Indra Saputra 015', '088548376624', 'Jl. Diponegoro No. 37, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(16, 'Hana Permata 016', '085888981219', 'Jl. Kenanga No. 91, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(17, 'Dewi Setiawan 017', '089709984603', 'Jl. Sudirman No. 117, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(18, 'Dewi Setiawan 018', '086496714126', 'Jl. Cendana No. 112, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(19, 'Hana Hidayat 019', '089570798240', 'Jl. Kenanga No. 114, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(20, 'Budi Setiawan 020', '080182759901', 'Jl. Anggrek No. 174, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(21, 'Dewi Pratama 021', '082684144948', 'Jl. Kenanga No. 45, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(22, 'Hana Santoso 022', '080353599684', 'Jl. Garuda No. 111, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(23, 'Budi Lestari 023', '087203657419', 'Jl. Sudirman No. 187, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(24, 'Citra Kusuma 024', '086637540745', 'Jl. Kenanga No. 42, Semarang', '2026-12-02 15:23:23', 'AKTIF'),
(25, 'Joko Pratama 025', '080369036216', 'Jl. Mawar No. 149, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(26, 'Hana Saputra 026', '083138353492', 'Jl. Kenanga No. 69, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(27, 'Gilang Permata 027', '086965585972', 'Jl. Sudirman No. 37, Semarang', '2026-12-02 15:23:23', 'AKTIF'),
(28, 'Citra Pratama 028', '085750609408', 'Jl. Garuda No. 185, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(29, 'Dewi Permata 029', '085456860750', 'Jl. Mawar No. 25, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(30, 'Eko Permata 030', '087045789050', 'Jl. Garuda No. 139, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(31, 'Hana Wijaya 031', '084527556043', 'Jl. Kenanga No. 132, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(32, 'Dewi Setiawan 032', '085492160632', 'Jl. Diponegoro No. 181, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(33, 'Citra Utami 033', '082664745536', 'Jl. Diponegoro No. 196, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(34, 'Budi Hidayat 034', '086691798229', 'Jl. Sudirman No. 15, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(35, 'Dewi Hidayat 035', '083553793889', 'Jl. Mawar No. 184, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(36, 'Budi Setiawan 036', '084056842610', 'Jl. Melati No. 197, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(37, 'Andi Kusuma 037', '084009185120', 'Jl. Diponegoro No. 101, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(38, 'Joko Kusuma 038', '084852237612', 'Jl. Flamboyan No. 138, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(39, 'Gilang Pratama 039', '089605664023', 'Jl. Garuda No. 5, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(40, 'Indra Kusuma 040', '080264401063', 'Jl. Melati No. 57, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(41, 'Budi Lestari 041', '085361802089', 'Jl. Melati No. 145, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(42, 'Indra Saputra 042', '083249409769', 'Jl. Melati No. 42, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(43, 'Andi Lestari 043', '082002402601', 'Jl. Kenanga No. 156, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(44, 'Joko Permata 044', '088428914554', 'Jl. Merpati No. 115, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(45, 'Citra Wijaya 045', '080141994180', 'Jl. Diponegoro No. 166, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(46, 'Fitri Lestari 046', '086418083660', 'Jl. Anggrek No. 189, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(47, 'Budi Pratama 047', '085646879333', 'Jl. Garuda No. 56, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(48, 'Citra Pratama 048', '086314988849', 'Jl. Diponegoro No. 8, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(49, 'Andi Wijaya 049', '088345933713', 'Jl. Melati No. 157, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(50, 'Dewi Wijaya 050', '089670199230', 'Jl. Merpati No. 108, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(51, 'Eko Permata 051', '082900362594', 'Jl. Sudirman No. 39, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(52, 'Andi Utami 052', '086127514509', 'Jl. Garuda No. 200, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(53, 'Eko Wijaya 053', '080844472265', 'Jl. Cendana No. 61, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(54, 'Joko Pratama 054', '082064646363', 'Jl. Diponegoro No. 191, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(55, 'Citra Lestari 055', '086627265956', 'Jl. Flamboyan No. 21, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(56, 'Andi Lestari 056', '081504289229', 'Jl. Melati No. 164, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(57, 'Citra Lestari 057', '084944296223', 'Jl. Sudirman No. 113, Semarang', '2026-12-02 15:23:23', 'AKTIF'),
(58, 'Citra Saputra 058', '089878708962', 'Jl. Flamboyan No. 75, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(59, 'Budi Santoso 059', '085896853754', 'Jl. Garuda No. 164, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(60, 'Citra Wijaya 060', '089856816688', 'Jl. Diponegoro No. 134, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(61, 'Indra Permata 061', '082554043897', 'Jl. Cendana No. 28, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(62, 'Dewi Hidayat 062', '082344930583', 'Jl. Merpati No. 77, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(63, 'Budi Kusuma 063', '089033210714', 'Jl. Flamboyan No. 115, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(64, 'Hana Wijaya 064', '085302523761', 'Jl. Cendana No. 23, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(65, 'Dewi Saputra 065', '084606904671', 'Jl. Diponegoro No. 42, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(66, 'Hana Pratama 066', '089878947175', 'Jl. Garuda No. 148, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(67, 'Budi Saputra 067', '083366999154', 'Jl. Kenanga No. 94, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(68, 'Indra Hidayat 068', '085225868071', 'Jl. Kenanga No. 97, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(69, 'Eko Pratama 069', '088818125127', 'Jl. Kenanga No. 77, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(70, 'Citra Permata 070', '080165961813', 'Jl. Anggrek No. 148, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(71, 'Joko Kusuma 071', '084782175379', 'Jl. Flamboyan No. 195, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(72, 'Budi Santoso 072', '086700523036', 'Jl. Mawar No. 119, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(73, 'Citra Santoso 073', '085315062334', 'Jl. Kenanga No. 158, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(74, 'Budi Kusuma 074', '084706004918', 'Jl. Cendana No. 51, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(75, 'Fitri Setiawan 075', '089628495825', 'Jl. Diponegoro No. 194, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(76, 'Gilang Kusuma 076', '081758646715', 'Jl. Diponegoro No. 50, Semarang', '2026-12-02 15:23:23', 'AKTIF'),
(77, 'Budi Santoso 077', '081200324204', 'Jl. Mawar No. 34, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(78, 'Budi Setiawan 078', '085205675144', 'Jl. Merpati No. 186, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(79, 'Joko Saputra 079', '080179849956', 'Jl. Cendana No. 128, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(80, 'Joko Hidayat 080', '086392368400', 'Jl. Cendana No. 185, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(81, 'Hana Saputra 081', '084860979518', 'Jl. Diponegoro No. 46, Semarang', '2026-12-02 15:23:23', 'AKTIF'),
(82, 'Joko Setiawan 082', '087741187613', 'Jl. Melati No. 157, Tangerang', '2026-12-02 15:23:23', 'AKTIF'),
(83, 'Joko Setiawan 083', '081924250323', 'Jl. Melati No. 99, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(84, 'Fitri Utami 084', '087968507342', 'Jl. Sudirman No. 166, Depok', '2026-12-02 15:23:23', 'AKTIF'),
(85, 'Fitri Pratama 085', '085370832751', 'Jl. Cendana No. 200, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(86, 'Andi Saputra 086', '084264516918', 'Jl. Garuda No. 90, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(87, 'Gilang Wijaya 087', '087289013021', 'Jl. Cendana No. 162, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(88, 'Hana Setiawan 088', '087245529552', 'Jl. Merpati No. 30, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(89, 'Dewi Wijaya 089', '086441771421', 'Jl. Kenanga No. 81, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(90, 'Indra Kusuma 090', '087492126401', 'Jl. Garuda No. 96, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(91, 'Dewi Saputra 091', '088984500373', 'Jl. Diponegoro No. 28, Bogor', '2026-12-02 15:23:23', 'AKTIF'),
(92, 'Fitri Saputra 092', '083880951138', 'Jl. Anggrek No. 164, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(93, 'Andi Kusuma 093', '088816875972', 'Jl. Cendana No. 32, Bandung', '2026-12-02 15:23:23', 'AKTIF'),
(94, 'Andi Saputra 094', '082683268536', 'Jl. Melati No. 59, Yogyakarta', '2026-12-02 15:23:23', 'AKTIF'),
(95, 'Budi Santoso 095', '080521274712', 'Jl. Garuda No. 144, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(96, 'Budi Saputra 096', '081908287910', 'Jl. Flamboyan No. 179, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(97, 'Citra Saputra 097', '089987541688', 'Jl. Merpati No. 15, Bekasi', '2026-12-02 15:23:23', 'AKTIF'),
(98, 'Eko Santoso 098', '089799394951', 'Jl. Cendana No. 1, Surabaya', '2026-12-02 15:23:23', 'AKTIF'),
(99, 'Budi Lestari 099', '086044200068', 'Jl. Anggrek No. 155, Malang', '2026-12-02 15:23:23', 'AKTIF'),
(100, 'Citra Kusuma 100', '082736439977', 'Jl. Cendana No. 144, Jakarta', '2026-12-02 15:23:23', 'AKTIF'),
(101, 'Gyuuu', NULL, 'Yuuu', '2026-12-11 11:28:03', 'AKTIF'),
(102, 'Rani', '097862939', 'Jskdhsis', '2026-12-11 13:30:40', 'AKTIF');

-- --------------------------------------------------------

--
-- Table structure for table `buku`
--

CREATE TABLE `buku` (
  `id_buku` bigint(20) NOT NULL,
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
(1, 'BK-A31A6BC2EE2911F1', 'Matematika Diskrit Jilid 001', 'Andi Hidayat', 'Pustaka Nusantara', 2019, 'Sastra', 0, 0, 8),
(2, 'BK-A31A7A5DEE2911F1', 'Ekonomi Mikro Jilid 002', 'Joko Saputra', 'Karya Cendekia', 2008, 'Sastra', 10, 10, 4),
(3, 'BK-A31A8268EE2911F1', 'Manajemen Proyek Jilid 003', 'Eko Hidayat', 'Karya Cendekia', 2013, 'Sains', 203, 203, 6),
(4, 'BK-A31A87A6EE2911F1', 'Fisika Modern Jilid 004', 'Hana Hidayat', 'Pustaka Nusantara', 2018, 'Sains', 0, 0, 9),
(5, 'BK-A31A8D16EE2911F1', 'Sastra Nusantara Jilid 005', 'Fitri Wijaya', 'Tunas Bangsa', 2023, 'Sastra', 0, 0, 4),
(6, 'BK-A31A9159EE2911F1', 'Sejarah Indonesia Jilid 006', 'Citra Setiawan', 'Tunas Bangsa', 2002, 'Sastra', 0, 0, 3),
(7, 'BK-A31A977AEE2911F1', 'Ekonomi Mikro Jilid 007', 'Budi Pratama', 'Bintang Literasi', 2002, 'Sejarah', 0, 0, 8),
(8, 'BK-A31A9BDFEE2911F1', 'Manajemen Proyek Jilid 008', 'Citra Permata', 'Karya Cendekia', 2016, 'Sejarah', 0, 0, 6),
(9, 'BK-A31AA020EE2911F1', 'Fisika Modern Jilid 009', 'Eko Santoso', 'Pustaka Nusantara', 2019, 'Sejarah', 0, 0, 3),
(10, 'BK-A31AA3F4EE2911F1', 'Fisika Modern Jilid 010', 'Hana Pratama', 'Tunas Bangsa', 2009, 'Teknologi', 0, 0, 6),
(11, 'BK-A31AA781EE2911F1', 'Jaringan Komputer Jilid 011', 'Hana Utami', 'Bintang Literasi', 2000, 'Teknologi', 0, 0, 9),
(12, 'BK-A31AAAB1EE2911F1', 'Sastra Nusantara Jilid 012', 'Budi Permata', 'Mitra Aksara', 2000, 'Teknologi', 0, 0, 2),
(13, 'BK-A31AAE00EE2911F1', 'Pemrograman Dasar Jilid 013', 'Citra Setiawan', 'Cahaya Ilmu', 2003, 'Ekonomi', 0, 0, 6),
(14, 'BK-A31AB136EE2911F1', 'Ekonomi Mikro Jilid 014', 'Budi Saputra', 'Mitra Aksara', 2016, 'Ekonomi', 0, 0, 4),
(15, 'BK-A31AB441EE2911F1', 'Manajemen Proyek Jilid 015', 'Dewi Pratama', 'Bintang Literasi', 2012, 'Sejarah', 0, 0, 5),
(16, 'BK-A31AB791EE2911F1', 'Manajemen Proyek Jilid 016', 'Hana Santoso', 'Tunas Bangsa', 2014, 'Ekonomi', 0, 0, 6),
(17, 'BK-A31ABB11EE2911F1', 'Pemrograman Dasar Jilid 017', 'Indra Hidayat', 'Karya Cendekia', 2005, 'Ekonomi', 0, 0, 9),
(18, 'BK-A31ABE06EE2911F1', 'Sejarah Indonesia Jilid 018', 'Citra Saputra', 'Pustaka Nusantara', 2024, 'Sastra', 0, 0, 9),
(19, 'BK-A31AC10FEE2911F1', 'Sastra Nusantara Jilid 019', 'Andi Pratama', 'Pustaka Nusantara', 2011, 'Ekonomi', 0, 0, 3),
(20, 'BK-A31AC3E6EE2911F1', 'Manajemen Proyek Jilid 020', 'Andi Kusuma', 'Cahaya Ilmu', 2025, 'Sains', 0, 0, 8),
(21, 'BK-A31AC6D5EE2911F1', 'Sastra Nusantara Jilid 021', 'Dewi Kusuma', 'Cahaya Ilmu', 2022, 'Ekonomi', 0, 0, 9),
(22, 'BK-A31AC9ADEE2911F1', 'Jaringan Komputer Jilid 022', 'Andi Lestari', 'Cahaya Ilmu', 2012, 'Sejarah', 0, 0, 10),
(23, 'BK-A31ACC97EE2911F1', 'Ekonomi Mikro Jilid 023', 'Joko Pratama', 'Mitra Aksara', 2004, 'Sastra', 0, 0, 3),
(24, 'BK-A31ACF70EE2911F1', 'Pemrograman Dasar Jilid 024', 'Indra Setiawan', 'Mitra Aksara', 2004, 'Sastra', 0, 0, 5),
(25, 'BK-A31AD25BEE2911F1', 'Matematika Diskrit Jilid 025', 'Indra Utami', 'Bintang Literasi', 2005, 'Sastra', 0, 0, 7),
(26, 'BK-A31AD551EE2911F1', 'Fisika Modern Jilid 026', 'Eko Santoso', 'Bintang Literasi', 2023, 'Sejarah', 0, 0, 9),
(27, 'BK-A31AD88BEE2911F1', 'Manajemen Proyek Jilid 027', 'Indra Hidayat', 'Karya Cendekia', 2007, 'Teknologi', 0, 0, 4),
(28, 'BK-A31ADB9BEE2911F1', 'Ekonomi Mikro Jilid 028', 'Gilang Kusuma', 'Cahaya Ilmu', 2003, 'Teknologi', 0, 0, 10),
(29, 'BK-A31ADEEDEE2911F1', 'Matematika Diskrit Jilid 029', 'Dewi Kusuma', 'Cahaya Ilmu', 2000, 'Sains', 0, 0, 9),
(30, 'BK-A31AE20EEE2911F1', 'Jaringan Komputer Jilid 030', 'Hana Saputra', 'Pustaka Nusantara', 2012, 'Ekonomi', 0, 0, 5),
(31, 'BK-A31AE4FBEE2911F1', 'Basis Data Jilid 031', 'Fitri Pratama', 'Tunas Bangsa', 2008, 'Ekonomi', 0, 0, 5),
(32, 'BK-A31AE85FEE2911F1', 'Matematika Diskrit Jilid 032', 'Hana Utami', 'Mitra Aksara', 2014, 'Sejarah', 0, 0, 9),
(33, 'BK-A31AEC96EE2911F1', 'Kecerdasan Buatan Jilid 033', 'Budi Saputra', 'Cahaya Ilmu', 2014, 'Teknologi', 0, 0, 3),
(34, 'BK-A31AF040EE2911F1', 'Basis Data Jilid 034', 'Dewi Permata', 'Mitra Aksara', 2018, 'Teknologi', 25, 25, 9),
(35, 'BK-A31AF369EE2911F1', 'Ekonomi Mikro Jilid 035', 'Dewi Pratama', 'Pustaka Nusantara', 2010, 'Sejarah', 0, 0, 7),
(36, 'BK-A31AF690EE2911F1', 'Kecerdasan Buatan Jilid 036', 'Gilang Permata', 'Tunas Bangsa', 2014, 'Sains', 0, 0, 5),
(37, 'BK-A31AFA0CEE2911F1', 'Sejarah Indonesia Jilid 037', 'Hana Santoso', 'Cahaya Ilmu', 2021, 'Sains', 0, 0, 5),
(38, 'BK-A31AFD20EE2911F1', 'Sastra Nusantara Jilid 038', 'Gilang Pratama', 'Mitra Aksara', 2012, 'Sastra', 0, 0, 8),
(39, 'BK-A31AFFF2EE2911F1', 'Matematika Diskrit Jilid 039', 'Budi Saputra', 'Mitra Aksara', 2020, 'Sejarah', 0, 0, 8),
(40, 'BK-A31B02B9EE2911F1', 'Fisika Modern Jilid 040', 'Citra Pratama', 'Karya Cendekia', 2020, 'Sastra', 0, 0, 4),
(41, 'BK-A31B058FEE2911F1', 'Manajemen Proyek Jilid 041', 'Dewi Santoso', 'Tunas Bangsa', 2006, 'Sastra', 0, 0, 3),
(42, 'BK-A31B084BEE2911F1', 'Pemrograman Dasar Jilid 042', 'Gilang Pratama', 'Cahaya Ilmu', 2025, 'Sains', 0, 0, 8),
(43, 'BK-A31B0B17EE2911F1', 'Sastra Nusantara Jilid 043', 'Fitri Wijaya', 'Cahaya Ilmu', 2005, 'Sains', 0, 0, 9),
(44, 'BK-A31B0DD4EE2911F1', 'Basis Data Jilid 044', 'Dewi Lestari', 'Pustaka Nusantara', 2025, 'Sastra', 0, 0, 9),
(45, 'BK-A31B1090EE2911F1', 'Ekonomi Mikro Jilid 045', 'Citra Utami', 'Karya Cendekia', 2020, 'Sastra', 0, 0, 4),
(46, 'BK-A31B133FEE2911F1', 'Kecerdasan Buatan Jilid 046', 'Joko Kusuma', 'Karya Cendekia', 2009, 'Sejarah', 0, 0, 7),
(47, 'BK-A31B15F4EE2911F1', 'Sastra Nusantara Jilid 047', 'Joko Wijaya', 'Pustaka Nusantara', 2002, 'Sains', 0, 0, 5),
(48, 'BK-A31B18A5EE2911F1', 'Sastra Nusantara Jilid 048', 'Hana Kusuma', 'Karya Cendekia', 2017, 'Sains', 0, 0, 8),
(49, 'BK-A31B1B68EE2911F1', 'Sejarah Indonesia Jilid 049', 'Gilang Pratama', 'Bintang Literasi', 2007, 'Teknologi', 0, 0, 3),
(50, 'BK-A31B1E28EE2911F1', 'Kecerdasan Buatan Jilid 050', 'Joko Setiawan', 'Pustaka Nusantara', 2016, 'Ekonomi', 0, 0, 4),
(51, 'BK-A31B20D8EE2911F1', 'Kecerdasan Buatan Jilid 051', 'Andi Saputra', 'Karya Cendekia', 2004, 'Sejarah', 0, 0, 3),
(52, 'BK-A31B2387EE2911F1', 'Ekonomi Mikro Jilid 052', 'Dewi Saputra', 'Karya Cendekia', 2024, 'Sejarah', 0, 0, 6),
(53, 'BK-A31B2643EE2911F1', 'Matematika Diskrit Jilid 053', 'Joko Wijaya', 'Tunas Bangsa', 2011, 'Sastra', 0, 0, 3),
(54, 'BK-A31B28F3EE2911F1', 'Ekonomi Mikro Jilid 054', 'Andi Kusuma', 'Tunas Bangsa', 2001, 'Sains', 0, 0, 6),
(55, 'BK-A31B2BB4EE2911F1', 'Matematika Diskrit Jilid 055', 'Joko Lestari', 'Cahaya Ilmu', 2023, 'Sastra', 0, 0, 2),
(56, 'BK-A31B2EC2EE2911F1', 'Matematika Diskrit Jilid 056', 'Citra Hidayat', 'Mitra Aksara', 2019, 'Sastra', 0, 0, 2),
(57, 'BK-A31B36AEEE2911F1', 'Manajemen Proyek Jilid 057', 'Andi Utami', 'Bintang Literasi', 2016, 'Sains', 0, 0, 2),
(58, 'BK-A31B3AC5EE2911F1', 'Sejarah Indonesia Jilid 058', 'Citra Lestari', 'Bintang Literasi', 2000, 'Sastra', 0, 0, 2),
(59, 'BK-A31B3E7CEE2911F1', 'Basis Data Jilid 059', 'Eko Utami', 'Bintang Literasi', 2014, 'Teknologi', 0, 0, 5),
(60, 'BK-A31B4241EE2911F1', 'Pemrograman Dasar Jilid 060', 'Indra Wijaya', 'Pustaka Nusantara', 2011, 'Ekonomi', 0, 0, 6),
(61, 'BK-A31B460FEE2911F1', 'Ekonomi Mikro Jilid 061', 'Citra Permata', 'Tunas Bangsa', 2003, 'Ekonomi', 0, 0, 8),
(62, 'BK-A31B49D3EE2911F1', 'Pemrograman Dasar Jilid 062', 'Budi Utami', 'Cahaya Ilmu', 2001, 'Sastra', 0, 0, 10),
(63, 'BK-A31B4D7FEE2911F1', 'Matematika Diskrit Jilid 063', 'Dewi Santoso', 'Pustaka Nusantara', 2006, 'Ekonomi', 0, 0, 2),
(64, 'BK-A31B5155EE2911F1', 'Matematika Diskrit Jilid 064', 'Budi Lestari', 'Tunas Bangsa', 2023, 'Sejarah', 0, 0, 10),
(65, 'BK-A31B5574EE2911F1', 'Sejarah Indonesia Jilid 065', 'Andi Wijaya', 'Cahaya Ilmu', 2015, 'Teknologi', 0, 0, 9),
(66, 'BK-A31B5919EE2911F1', 'Manajemen Proyek Jilid 066', 'Fitri Lestari', 'Mitra Aksara', 2016, 'Ekonomi', 0, 0, 4),
(67, 'BK-A31B5CC0EE2911F1', 'Fisika Modern Jilid 067', 'Fitri Setiawan', 'Cahaya Ilmu', 2000, 'Sastra', 0, 0, 4),
(68, 'BK-A31B605BEE2911F1', 'Sastra Nusantara Jilid 068', 'Budi Santoso', 'Karya Cendekia', 2009, 'Sastra', 0, 0, 9),
(69, 'BK-A31B6409EE2911F1', 'Sejarah Indonesia Jilid 069', 'Budi Kusuma', 'Pustaka Nusantara', 2001, 'Sains', 0, 0, 3),
(70, 'BK-A31B67A4EE2911F1', 'Kecerdasan Buatan Jilid 070', 'Citra Santoso', 'Bintang Literasi', 2007, 'Sejarah', 0, 0, 3),
(71, 'BK-A31B6B4AEE2911F1', 'Jaringan Komputer Jilid 071', 'Andi Santoso', 'Pustaka Nusantara', 2003, 'Sains', 0, 0, 3),
(72, 'BK-A31B6EEDEE2911F1', 'Kecerdasan Buatan Jilid 072', 'Budi Hidayat', 'Karya Cendekia', 2024, 'Sejarah', 0, 0, 10),
(73, 'BK-A31B72FBEE2911F1', 'Matematika Diskrit Jilid 073', 'Citra Setiawan', 'Pustaka Nusantara', 2021, 'Sejarah', 0, 0, 7),
(74, 'BK-A31B76DAEE2911F1', 'Sejarah Indonesia Jilid 074', 'Andi Hidayat', 'Mitra Aksara', 2008, 'Sains', 0, 0, 10),
(75, 'BK-A31B7AD5EE2911F1', 'Fisika Modern Jilid 075', 'Citra Permata', 'Tunas Bangsa', 2000, 'Sains', 0, 0, 6),
(76, 'BK-A31B7EA2EE2911F1', 'Sejarah Indonesia Jilid 076', 'Fitri Permata', 'Cahaya Ilmu', 2014, 'Ekonomi', 0, 0, 3),
(77, 'BK-A31B8291EE2911F1', 'Sastra Nusantara Jilid 077', 'Eko Utami', 'Bintang Literasi', 2009, 'Sains', 0, 0, 5),
(78, 'BK-A31B864AEE2911F1', 'Basis Data Jilid 078', 'Gilang Hidayat', 'Cahaya Ilmu', 2012, 'Sejarah', 0, 0, 4),
(79, 'BK-A31B89EDEE2911F1', 'Pemrograman Dasar Jilid 079', 'Gilang Saputra', 'Bintang Literasi', 2014, 'Teknologi', 0, 0, 6),
(80, 'BK-A31B8D8BEE2911F1', 'Matematika Diskrit Jilid 080', 'Indra Setiawan', 'Cahaya Ilmu', 2002, 'Ekonomi', 0, 0, 2),
(81, 'BK-A31B9132EE2911F1', 'Sastra Nusantara Jilid 081', 'Dewi Kusuma', 'Cahaya Ilmu', 2013, 'Sejarah', 0, 0, 10),
(82, 'BK-A31B94C9EE2911F1', 'Sejarah Indonesia Jilid 082', 'Budi Hidayat', 'Karya Cendekia', 2000, 'Ekonomi', 0, 0, 5),
(83, 'BK-A31B9899EE2911F1', 'Pemrograman Dasar Jilid 083', 'Eko Hidayat', 'Tunas Bangsa', 2002, 'Sejarah', 0, 0, 5),
(84, 'BK-A31B9C2DEE2911F1', 'Ekonomi Mikro Jilid 084', 'Joko Hidayat', 'Cahaya Ilmu', 2022, 'Sastra', 0, 0, 10),
(85, 'BK-A31B9FEAEE2911F1', 'Jaringan Komputer Jilid 085', 'Eko Permata', 'Mitra Aksara', 2005, 'Ekonomi', 0, 0, 4),
(86, 'BK-A31BA37FEE2911F1', 'Matematika Diskrit Jilid 086', 'Dewi Santoso', 'Mitra Aksara', 2008, 'Sejarah', 0, 0, 2),
(87, 'BK-A31BA70DEE2911F1', 'Sejarah Indonesia Jilid 087', 'Gilang Pratama', 'Bintang Literasi', 2017, 'Sastra', 0, 0, 10),
(88, 'BK-A31BAAC2EE2911F1', 'Kecerdasan Buatan Jilid 088', 'Indra Lestari', 'Tunas Bangsa', 2002, 'Sastra', 0, 0, 6),
(89, 'BK-A31BAEA8EE2911F1', 'Ekonomi Mikro Jilid 089', 'Eko Utami', 'Mitra Aksara', 2011, 'Teknologi', 0, 0, 5),
(90, 'BK-A31BB25BEE2911F1', 'Jaringan Komputer Jilid 090', 'Eko Santoso', 'Karya Cendekia', 2012, 'Sains', 0, 0, 6),
(91, 'BK-A31BB5F2EE2911F1', 'Pemrograman Dasar Jilid 091', 'Gilang Lestari', 'Tunas Bangsa', 2009, 'Ekonomi', 0, 0, 10),
(92, 'BK-A31BB99AEE2911F1', 'Ekonomi Mikro Jilid 092', 'Gilang Kusuma', 'Cahaya Ilmu', 2005, 'Sains', 0, 0, 3),
(93, 'BK-A31BBD41EE2911F1', 'Kecerdasan Buatan Jilid 093', 'Joko Hidayat', 'Bintang Literasi', 2009, 'Teknologi', 0, 0, 5),
(94, 'BK-A31BC10EEE2911F1', 'Matematika Diskrit Jilid 094', 'Andi Saputra', 'Bintang Literasi', 2009, 'Teknologi', 0, 0, 6),
(95, 'BK-A31BC4A2EE2911F1', 'Jaringan Komputer Jilid 095', 'Fitri Pratama', 'Karya Cendekia', 2011, 'Ekonomi', 0, 0, 5),
(96, 'BK-A31BCA44EE2911F1', 'Basis Data Jilid 096', 'Dewi Kusuma', 'Pustaka Nusantara', 2017, 'Ekonomi', 0, 0, 6),
(97, 'BK-A31BD0FAEE2911F1', 'Kecerdasan Buatan Jilid 097', 'Budi Hidayat', 'Karya Cendekia', 2004, 'Sejarah', 0, 0, 8),
(98, 'BK-A31BD578EE2911F1', 'Ekonomi Mikro Jilid 098', 'Hana Setiawan', 'Karya Cendekia', 2021, 'Ekonomi', 0, 0, 7),
(99, 'BK-A31BD95EEE2911F1', 'Sastra Nusantara Jilid 099', 'Andi Utami', 'Bintang Literasi', 2019, 'Ekonomi', 0, 0, 5),
(100, 'BK-A31BDD2DEE2911F1', 'Pemrograman Dasar Jilid 100', 'Andi Lestari', 'Pustaka Nusantara', 2019, 'Sastra', 0, 0, 3),
(128, '1', 'Test1', 'Ngarang', 'Terbitdewe', 2026, 'Gajelas', 0, 0, 1),
(129, '600', 'Oek oek', 'Aziz', 'Aziz', 2021, 'Jj', 0, 0, 600),
(130, '45', 'Prabowo hebat', 'Ri Indonesia', 'Airlangga', 2026, 'Fiksi', 0, 0, 50),
(131, 'BK5865897', 'Islam ala prabowo', 'Yuni', 'Ukoo', 2028, 'Gsjd', 0, 0, 12);

-- --------------------------------------------------------

--
-- Table structure for table `mutasi_stok_buku`
--

CREATE TABLE `mutasi_stok_buku` (
  `id_mutasi` bigint(20) NOT NULL,
  `tanggal` datetime NOT NULL DEFAULT current_timestamp(),
  `id_buku` bigint(20) NOT NULL,
  `jenis` enum('PENGADAAN','PINJAM','KEMBALI') NOT NULL,
  `jumlah` int(11) NOT NULL,
  `stok_sebelum` int(11) NOT NULL,
  `stok_sesudah` int(11) NOT NULL,
  `id_pengadaan` bigint(20) DEFAULT NULL,
  `id_peminjaman` bigint(20) DEFAULT NULL
) ;

--
-- Dumping data for table `mutasi_stok_buku`
--

INSERT INTO `mutasi_stok_buku` (`id_mutasi`, `tanggal`, `id_buku`, `jenis`, `jumlah`, `stok_sebelum`, `stok_sesudah`, `id_pengadaan`, `id_peminjaman`) VALUES
(1, '2026-12-02 15:23:25', 2, 'PENGADAAN', 10, 0, 10, 1, NULL),
(2, '2026-12-02 15:23:26', 3, 'PENGADAAN', 10, 0, 10, 2, NULL),
(3, '2026-12-02 15:23:26', 3, 'PINJAM', 1, 10, 9, NULL, 1),
(4, '2026-12-02 15:23:26', 3, 'KEMBALI', 1, 9, 10, NULL, 1),
(5, '2026-12-02 19:11:16', 3, 'PENGADAAN', 15, 10, 25, 3, NULL),
(6, '2026-12-02 23:52:58', 3, 'PENGADAAN', 45, 30, 75, 4, NULL),
(7, '2026-12-08 17:29:29', 3, 'PENGADAAN', 10, 75, 85, 5, NULL),
(8, '2026-12-11 11:27:32', 3, 'PENGADAAN', 50, 85, 135, 6, NULL),
(9, '2026-12-11 11:43:59', 3, 'PENGADAAN', 30, 130, 160, 7, NULL),
(10, '2026-12-11 13:28:00', 3, 'PENGADAAN', 43, 160, 203, 8, NULL),
(11, '2026-12-11 13:43:00', 34, 'PENGADAAN', 25, 0, 25, 9, NULL);

-- --------------------------------------------------------

--
-- Table structure for table `pemasok`
--

CREATE TABLE `pemasok` (
  `id_pemasok` bigint(20) NOT NULL,
  `nama_pemasok` varchar(100) NOT NULL,
  `telepon` varchar(25) DEFAULT NULL,
  `alamat` varchar(255) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

--
-- Dumping data for table `pemasok`
--

INSERT INTO `pemasok` (`id_pemasok`, `nama_pemasok`, `telepon`, `alamat`) VALUES
(1, 'PT Prima Nusantara 001', '082368511606', 'Jl. Pelabuhan No. 74, Bekasi'),
(2, 'UD Surya Pustaka 002', '087622899932', 'Jl. Ahmad Yani No. 43, Semarang'),
(3, 'PT Tunas Pustaka 003', '083355491434', 'Jl. Diponegoro No. 94, Surabaya'),
(4, 'UD Cahaya Cendekia 004', '080419187657', 'Jl. Ahmad Yani No. 74, Bandung'),
(5, 'CV Tunas Distribusi 005', '087466951652', 'Jl. Raya No. 103, Bekasi'),
(6, 'PT Karya Literasi 006', '088359192962', 'Jl. Diponegoro No. 194, Bogor'),
(7, 'UD Mitra Buku 007', '087548286372', 'Jl. Diponegoro No. 25, Bekasi'),
(8, 'CV Bintang Aksara 008', '084412108822', 'Jl. Raya No. 106, Bekasi'),
(9, 'PT Sentosa Buku 009', '084536812561', 'Jl. Percetakan No. 182, Bogor'),
(10, 'PT Prima Utama 010', '088392706996', 'Jl. Diponegoro No. 154, Solo'),
(11, 'UD Prima Buku 011', '080863179295', 'Jl. Percetakan No. 188, Malang'),
(12, 'PT Berkah Buku 012', '084268174026', 'Jl. Industri No. 31, Bekasi'),
(13, 'PT Sentosa Aksara 013', '084726391932', 'Jl. Diponegoro No. 181, Bekasi'),
(14, 'UD Tunas Buku 014', '089642845224', 'Jl. Gatot Subroto No. 181, Surabaya'),
(15, 'CV Surya Niaga 015', '081277410938', 'Jl. Ahmad Yani No. 23, Solo'),
(16, 'UD Berkah Pustaka 016', '080810894110', 'Jl. Percetakan No. 52, Semarang'),
(17, 'PT Surya Aksara 017', '087773671809', 'Jl. Industri No. 188, Bekasi'),
(18, 'UD Cahaya Niaga 018', '086691055592', 'Jl. Diponegoro No. 47, Surabaya'),
(19, 'CV Prima Buku 019', '088260433485', 'Jl. Veteran No. 100, Medan'),
(20, 'UD Prima Cendekia 020', '087805472452', 'Jl. Sudirman No. 90, Bekasi'),
(21, 'CV Tunas Buku 021', '082864987741', 'Jl. Niaga No. 23, Malang'),
(22, 'CV Sentosa Cendekia 022', '087929737519', 'Jl. Diponegoro No. 137, Bekasi'),
(23, 'UD Prima Niaga 023', '085762497005', 'Jl. Percetakan No. 56, Bogor'),
(24, 'PT Mitra Niaga 024', '082652506784', 'Jl. Diponegoro No. 90, Surabaya'),
(25, 'PT Surya Pustaka 025', '084124510683', 'Jl. Ahmad Yani No. 25, Jakarta'),
(26, 'CV Mitra Utama 026', '088739588035', 'Jl. Gatot Subroto No. 49, Solo'),
(27, 'UD Mitra Pustaka 027', '084154177004', 'Jl. Veteran No. 141, Bekasi'),
(28, 'CV Surya Jaya 028', '086331795739', 'Jl. Percetakan No. 100, Tangerang'),
(29, 'UD Bintang Cendekia 029', '084505272381', 'Jl. Ahmad Yani No. 173, Bogor'),
(30, 'PT Berkah Buku 030', '088832813742', 'Jl. Niaga No. 189, Semarang'),
(31, 'UD Surya Buku 031', '086956257714', 'Jl. Percetakan No. 17, Bogor'),
(32, 'PT Prima Pustaka 032', '083260968665', 'Jl. Diponegoro No. 10, Medan'),
(33, 'PT Tunas Utama 033', '087421517630', 'Jl. Percetakan No. 34, Jakarta'),
(34, 'CV Surya Literasi 034', '082808147997', 'Jl. Ahmad Yani No. 91, Tangerang'),
(35, 'PT Prima Distribusi 035', '085629730928', 'Jl. Sudirman No. 2, Medan'),
(36, 'PT Sumber Aksara 036', '088391047463', 'Jl. Sudirman No. 38, Semarang'),
(37, 'UD Bintang Utama 037', '085337161352', 'Jl. Industri No. 95, Semarang'),
(38, 'PT Mitra Utama 038', '089977640314', 'Jl. Pelabuhan No. 7, Malang'),
(39, 'CV Cahaya Distribusi 039', '087104615976', 'Jl. Raya No. 111, Bogor'),
(40, 'PT Sumber Aksara 040', '080447582779', 'Jl. Pelabuhan No. 6, Solo'),
(41, 'PT Berkah Utama 041', '083460383744', 'Jl. Percetakan No. 42, Surabaya'),
(42, 'UD Mitra Cendekia 042', '086922320851', 'Jl. Niaga No. 123, Tangerang'),
(43, 'CV Bintang Cendekia 043', '086119308337', 'Jl. Diponegoro No. 80, Jakarta'),
(44, 'PT Berkah Literasi 044', '088606178479', 'Jl. Ahmad Yani No. 161, Semarang'),
(45, 'CV Berkah Distribusi 045', '088783776721', 'Jl. Percetakan No. 136, Bekasi'),
(46, 'UD Sumber Literasi 046', '089318770421', 'Jl. Industri No. 111, Bekasi'),
(47, 'PT Bintang Pustaka 047', '088914375322', 'Jl. Pelabuhan No. 92, Jakarta'),
(48, 'UD Prima Aksara 048', '086874997380', 'Jl. Gatot Subroto No. 176, Jakarta'),
(49, 'CV Prima Utama 049', '086072351323', 'Jl. Diponegoro No. 67, Bogor'),
(50, 'UD Mitra Utama 050', '089941337536', 'Jl. Raya No. 189, Bekasi'),
(51, 'UD Sumber Jaya 051', '087996821708', 'Jl. Niaga No. 69, Surabaya'),
(52, 'PT Karya Literasi 052', '081519289567', 'Jl. Niaga No. 89, Tangerang'),
(53, 'PT Berkah Aksara 053', '085160285676', 'Jl. Gatot Subroto No. 28, Medan'),
(54, 'UD Berkah Niaga 054', '088921844893', 'Jl. Ahmad Yani No. 107, Bandung'),
(55, 'PT Bintang Distribusi 055', '085437748884', 'Jl. Diponegoro No. 90, Semarang'),
(56, 'CV Tunas Literasi 056', '085666222922', 'Jl. Percetakan No. 129, Medan'),
(57, 'PT Berkah Buku 057', '083867799978', 'Jl. Ahmad Yani No. 194, Semarang'),
(58, 'UD Surya Utama 058', '088256603664', 'Jl. Pelabuhan No. 179, Jakarta'),
(59, 'CV Prima Jaya 059', '087692212450', 'Jl. Industri No. 157, Solo'),
(60, 'UD Bintang Literasi 060', '088676479681', 'Jl. Ahmad Yani No. 144, Malang'),
(61, 'UD Mitra Aksara 061', '088416781377', 'Jl. Pelabuhan No. 133, Jakarta'),
(62, 'PT Sumber Pustaka 062', '084762167692', 'Jl. Raya No. 70, Tangerang'),
(63, 'PT Cahaya Literasi 063', '083495701396', 'Jl. Pelabuhan No. 37, Bekasi'),
(64, 'PT Tunas Distribusi 064', '085273602842', 'Jl. Pelabuhan No. 115, Bekasi'),
(65, 'PT Sumber Jaya 065', '080634382926', 'Jl. Pelabuhan No. 20, Bandung'),
(66, 'PT Berkah Pustaka 066', '088464111172', 'Jl. Percetakan No. 145, Solo'),
(67, 'PT Mitra Cendekia 067', '085167813128', 'Jl. Raya No. 51, Bandung'),
(68, 'PT Mitra Literasi 068', '086134071923', 'Jl. Pelabuhan No. 123, Bekasi'),
(69, 'PT Karya Nusantara 069', '088834288920', 'Jl. Sudirman No. 10, Tangerang'),
(70, 'UD Tunas Nusantara 070', '085051385681', 'Jl. Diponegoro No. 194, Bogor'),
(71, 'UD Sumber Niaga 071', '087503876031', 'Jl. Industri No. 2, Solo'),
(72, 'CV Prima Nusantara 072', '085962284147', 'Jl. Industri No. 50, Surabaya'),
(73, 'CV Mitra Jaya 073', '089199490788', 'Jl. Sudirman No. 20, Bogor'),
(74, 'CV Prima Niaga 074', '082588270476', 'Jl. Gatot Subroto No. 11, Malang'),
(75, 'CV Prima Literasi 075', '083446729288', 'Jl. Raya No. 151, Tangerang'),
(76, 'PT Tunas Buku 076', '082403419085', 'Jl. Veteran No. 48, Surabaya'),
(77, 'CV Berkah Buku 077', '087368886654', 'Jl. Raya No. 154, Tangerang'),
(78, 'UD Tunas Buku 078', '081180284080', 'Jl. Raya No. 31, Solo'),
(79, 'UD Karya Jaya 079', '081909417334', 'Jl. Niaga No. 196, Bekasi'),
(80, 'UD Surya Buku 080', '085366764176', 'Jl. Diponegoro No. 139, Medan'),
(81, 'CV Cahaya Jaya 081', '083607835000', 'Jl. Gatot Subroto No. 130, Jakarta'),
(82, 'PT Cahaya Distribusi 082', '084829141781', 'Jl. Percetakan No. 122, Semarang'),
(83, 'PT Karya Niaga 083', '089388918363', 'Jl. Industri No. 80, Solo'),
(84, 'PT Tunas Niaga 084', '083090568178', 'Jl. Industri No. 54, Surabaya'),
(85, 'PT Sentosa Cendekia 085', '084407369321', 'Jl. Veteran No. 118, Malang'),
(86, 'PT Sumber Cendekia 086', '084154439227', 'Jl. Sudirman No. 146, Solo'),
(87, 'PT Bintang Niaga 087', '088054128110', 'Jl. Raya No. 105, Medan'),
(88, 'CV Sentosa Pustaka 088', '082217184260', 'Jl. Industri No. 111, Tangerang'),
(89, 'CV Karya Distribusi 089', '085845779931', 'Jl. Ahmad Yani No. 58, Jakarta'),
(90, 'PT Sentosa Nusantara 090', '080046757990', 'Jl. Percetakan No. 200, Semarang'),
(91, 'UD Berkah Niaga 091', '082013941846', 'Jl. Percetakan No. 135, Tangerang'),
(92, 'UD Mitra Utama 092', '088430120962', 'Jl. Sudirman No. 93, Bekasi'),
(93, 'PT Karya Pustaka 093', '089969771681', 'Jl. Ahmad Yani No. 77, Surabaya'),
(94, 'PT Karya Pustaka 094', '087948933754', 'Jl. Veteran No. 45, Semarang'),
(95, 'PT Cahaya Jaya 095', '081753207158', 'Jl. Ahmad Yani No. 171, Tangerang'),
(96, 'CV Cahaya Distribusi 096', '087011050253', 'Jl. Percetakan No. 50, Medan'),
(97, 'CV Surya Niaga 097', '082470827905', 'Jl. Sudirman No. 191, Bandung'),
(98, 'UD Tunas Pustaka 098', '082796786243', 'Jl. Pelabuhan No. 88, Solo'),
(99, 'UD Surya Pustaka 099', '082555477165', 'Jl. Niaga No. 160, Tangerang'),
(100, 'UD Prima Jaya 100', '080740199965', 'Jl. Percetakan No. 30, Malang');

-- --------------------------------------------------------

--
-- Table structure for table `peminjaman`
--

CREATE TABLE `peminjaman` (
  `id_peminjaman` bigint(20) NOT NULL,
  `tanggal_pinjam` datetime NOT NULL DEFAULT current_timestamp(),
  `tanggal_jatuh_tempo` datetime NOT NULL,
  `tanggal_kembali` datetime DEFAULT NULL,
  `id_anggota` bigint(20) NOT NULL,
  `id_buku` bigint(20) NOT NULL,
  `status` enum('DIPINJAM','DIKEMBALIKAN') NOT NULL DEFAULT 'DIPINJAM',
  `denda` decimal(15,2) NOT NULL DEFAULT 0.00
) ;

--
-- Dumping data for table `peminjaman`
--

INSERT INTO `peminjaman` (`id_peminjaman`, `tanggal_pinjam`, `tanggal_jatuh_tempo`, `tanggal_kembali`, `id_anggota`, `id_buku`, `status`, `denda`) VALUES
(1, '2026-12-02 15:23:26', '2026-12-09 15:23:26', '2026-12-02 15:23:26', 5, 3, 'DIKEMBALIKAN', 0.00);

-- --------------------------------------------------------

--
-- Table structure for table `pengadaan`
--

CREATE TABLE `pengadaan` (
  `id_pengadaan` bigint(20) NOT NULL,
  `tanggal` datetime NOT NULL DEFAULT current_timestamp(),
  `id_pemasok` bigint(20) NOT NULL,
  `id_buku` bigint(20) NOT NULL,
  `jumlah` int(11) NOT NULL,
  `harga_beli` decimal(15,2) NOT NULL,
  `total` decimal(25,2) GENERATED ALWAYS AS (`jumlah` * `harga_beli`) STORED
) ;

--
-- Dumping data for table `pengadaan`
--

INSERT INTO `pengadaan` (`id_pengadaan`, `tanggal`, `id_pemasok`, `id_buku`, `jumlah`, `harga_beli`) VALUES
(1, '2026-12-02 15:23:25', 2, 2, 10, 85000.00),
(2, '2026-12-02 15:23:26', 2, 3, 10, 85000.00),
(3, '2026-12-02 19:11:16', 3, 3, 15, 7000.00),
(4, '2026-12-02 23:52:58', 3, 3, 45, 50000.00),
(5, '2026-12-08 17:29:29', 3, 3, 10, 15000.00),
(6, '2026-12-11 11:27:32', 3, 3, 50, 76000.00),
(7, '2026-12-11 11:43:59', 3, 3, 30, 78000.00),
(8, '2026-12-11 13:28:00', 3, 3, 43, 76000.00),
(9, '2026-12-11 13:43:00', 23, 34, 25, 76000.00);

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
  MODIFY `id_anggota` bigint(20) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=103;

--
-- AUTO_INCREMENT for table `buku`
--
ALTER TABLE `buku`
  MODIFY `id_buku` bigint(20) NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `mutasi_stok_buku`
--
ALTER TABLE `mutasi_stok_buku`
  MODIFY `id_mutasi` bigint(20) NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `pemasok`
--
ALTER TABLE `pemasok`
  MODIFY `id_pemasok` bigint(20) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=101;

--
-- AUTO_INCREMENT for table `peminjaman`
--
ALTER TABLE `peminjaman`
  MODIFY `id_peminjaman` bigint(20) NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT for table `pengadaan`
--
ALTER TABLE `pengadaan`
  MODIFY `id_pengadaan` bigint(20) NOT NULL AUTO_INCREMENT;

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
