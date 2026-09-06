<?php
header('Content-Type: application/json');

$host = getenv('DB_HOST') ?: 'mysql';
$port = getenv('DB_PORT') ?: '3306';
$name = getenv('DB_NAME') ?: 'myapp';
$user = getenv('DB_USER') ?: 'myapp_user';
$pass = getenv('DB_PASS') ?: '';

$response = [
    'status' => 'ok',
    'timestamp' => time(),
    'php_version' => PHP_VERSION,
    'database' => 'unconnected'
];

try {
    $pdo = new PDO(
        "mysql:host={$host};port={$port};dbname={$name};charset=utf8mb4",
        $user,
        $pass,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]
    );

    $stmt = $pdo->query("SELECT id, name, email, created_at FROM users LIMIT 10");
    $users = $stmt->fetchAll();

    $response['database'] = 'connected';
    $response['sample_data'] = $users;
} catch (PDOException $e) {
    http_response_code(500);
    $response['status'] = 'error';
    $response['error'] = 'Database connection failed: ' . $e->getMessage();
}

echo json_encode($response, JSON_PRETTY_PRINT);
