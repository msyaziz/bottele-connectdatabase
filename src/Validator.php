<?php
declare(strict_types=1);

final class Validator
{
    /**
     * @return array{0: bool, 1: mixed, 2: ?string}
     */
    public static function check(array $rule, string $input): array
    {
        $label = (string) ($rule['label'] ?? 'Nilai');
        $type = (string) ($rule['type'] ?? 'string');
        $required = (bool) ($rule['required'] ?? true);

        if (!mb_check_encoding($input, 'UTF-8')) {
            return [false, null, "$label harus berupa teks UTF-8 yang valid."];
        }

        $trimmed = trim($input);

        if ($type === 'string') {
            if ($trimmed === '') {
                if ($required) {
                    return [false, null, "$label tidak boleh kosong."];
                }
                return [true, null, null];
            }
            $max = isset($rule['max']) ? (int) $rule['max'] : null;
            $len = mb_strlen($trimmed, 'UTF-8');
            if ($max !== null && $len > $max) {
                return [false, null, "$label maksimal $max karakter (saat ini $len)."];
            }
            return [true, $trimmed, null];
        }

        if ($type === 'int') {
            if (preg_match('/^\d{1,10}$/', $trimmed) !== 1) {
                return [false, null, "$label harus berupa angka bulat tanpa titik, koma, atau tanda minus."];
            }
            $val = (int) $trimmed;
            $min = isset($rule['min']) ? (int) $rule['min'] : 0;
            $max = isset($rule['max']) ? (int) $rule['max'] : 2147483647;
            if ($val < $min || $val > $max) {
                return [false, null, "$label harus di antara $min dan $max."];
            }
            return [true, $val, null];
        }

        if ($type === 'decimal') {
            if (preg_match('/^\d{1,13}(\.\d{1,2})?$/', $trimmed) !== 1) {
                return [false, null, "$label harus angka desimal valid tanpa pemisah ribuan (contoh: 85000 atau 85000.50)."];
            }
            if (preg_match('/^0+(\.0+)?$/', $trimmed) === 1 || (float) $trimmed <= 0.0) {
                return [false, null, "$label harus lebih dari 0."];
            }
            return [true, $trimmed, null];
        }

        if ($type === 'enum') {
            $options = $rule['options'] ?? [];
            foreach ($options as $opt) {
                if (strcasecmp($trimmed, (string) $opt) === 0) {
                    return [true, (string) $opt, null];
                }
            }
            return [false, null, "$label harus salah satu dari: " . implode(', ', $options) . '.'];
        }

        if ($type === 'ref') {
            if (preg_match('/^\d{1,10}$/', $trimmed) !== 1) {
                return [false, null, "$label harus berupa angka ID positif."];
            }
            $val = (int) $trimmed;
            if ($val <= 0 || $val > 2147483647) {
                return [false, null, "$label harus angka ID positif yang valid."];
            }
            return [true, $val, null];
        }

        return [false, null, "Aturan validasi tidak dikenal untuk $label."];
    }
}
