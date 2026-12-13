-- Tabla de usuarios mínima. Las tablas api_logs y login_attempts se crean solas.
CREATE TABLE users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    email VARCHAR(190) NOT NULL UNIQUE,
    password VARCHAR(255) NOT NULL,
    role VARCHAR(20) NOT NULL DEFAULT 'user',
    deleted_at DATETIME NULL
);

-- Primer administrador: genera el hash y pégalo abajo
--   php -r 'echo password_hash("tu-clave-de-12-o-mas", PASSWORD_DEFAULT), PHP_EOL;'
-- INSERT INTO users (email, password, role) VALUES ('admin@tudominio.com', 'HASH', 'admin');
