<?php
$host = "localhost";
$db_name = "bluestones_sms";
$db_user = "root";
$db_pass = "";

$conn = new mysqli($host, $db_name, $db_user, $db_pass);
if($conn->connect_error) {
    http_response_code(500);
    echo json_encode([
        "success" => false,
        "message" => "Database connection failed: ".$conn->connect_error
    ]);
    exit;
}
$conn->set_charset("utf8mb4");
?>