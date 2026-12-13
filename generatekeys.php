<?php
declare(strict_types=1);

echo "--- GENERADOR DE LLAVES DASH (PHP 8.4) ---\n\n";

// 1. APP_KEY y JWT_SECRET (32 bytes = 256 bits, estándar AES-256)
$appKey = bin2hex(random_bytes(32));
$jwtSecret = bin2hex(random_bytes(32));

echo "APP_KEY=" . $appKey . "\n";
echo "JWT_SECRET=" . $jwtSecret . "\n\n";

// 2. Claves VAPID (Web Push, curva prime256v1)
// Web Push espera el punto público sin comprimir (65 bytes) y el escalar
// privado (32 bytes), ambos en Base64 URL sin relleno.
echo "Generando llaves VAPID (Web Push)...\n";

$res = openssl_pkey_new([
    "curve_name" => "prime256v1",
    "private_key_type" => OPENSSL_KEYTYPE_EC,
]);
$ec = openssl_pkey_get_details($res)['ec'];

function base64Url(string $bytes): string {
    return rtrim(strtr(base64_encode($bytes), '+/', '-_'), '=');
}

function pad32(string $bytes): string {
    return str_pad($bytes, 32, "\0", STR_PAD_LEFT);
}

echo "VAPID_PUBLIC_KEY=" . base64Url("\x04" . pad32($ec['x']) . pad32($ec['y'])) . "\n";
echo "VAPID_PRIVATE_KEY=" . base64Url(pad32($ec['d'])) . "\n";

echo "\n--- Copia estas líneas en tu archivo .env ---\n";