<?php
/**
 * Cafe Aurora — Modulo legado
 * GET /legacy/inventory  ->  inventario en solo lectura, en JSON.
 * Sirve para comparar existencias contra la Catalog API del cluster.
 */
declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
header('X-Content-Type-Options: nosniff');
header('Cache-Control: no-store');

if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
    http_response_code(405);
    echo json_encode(['error' => 'Solo se permite GET en este endpoint']);
    exit;
}

$config = parse_ini_file('/etc/aurora/legacy.ini');

try {
    $pdo = new PDO(
        "mysql:host=127.0.0.1;dbname={$config['db']};charset=utf8mb4",
        $config['user'],
        $config['pass'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );

    $filas = $pdo->query(
        'SELECT sku, nombre, existencias, bodega, actualizado
         FROM inventario ORDER BY sku'
    )->fetchAll(PDO::FETCH_ASSOC);

    foreach ($filas as &$f) {
        $f['existencias'] = (int) $f['existencias'];
    }
    unset($f);

    echo json_encode([
        'origen'     => 'legacy-xampp',
        'generado'   => date('c'),
        'total'      => count($filas),
        'inventario' => $filas,
    ], JSON_UNESCAPED_UNICODE | JSON_PRETTY_PRINT);

} catch (PDOException $e) {
    http_response_code(503);
    error_log('legacy/inventory: ' . $e->getMessage());
    echo json_encode(['error' => 'El inventario legado no esta disponible']);
}
