# syntax=docker/dockerfile:1
FROM php:8.3-apache

RUN apt-get update && apt-get install -y \
    libpq-dev \
    libonig-dev \
    && docker-php-ext-install pdo_pgsql mbstring \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /var/www/html

COPY . .

RUN sed -i 's|/var/www/html|/var/www/html/public|g' \
    /etc/apache2/sites-available/000-default.conf

# Initialize PostgreSQL on first startup
COPY <<'PHP' /usr/local/bin/init-db.php
<?php
require '/var/www/html/app/db.php';

$pdo = db();
$pdo->beginTransaction();

try {
    $pdo->exec('SELECT pg_advisory_xact_lock(739201)');

    $count = $pdo->query("
        SELECT COUNT(*)
        FROM information_schema.tables
        WHERE table_schema = 'public'
          AND table_type = 'BASE TABLE'
    ")->fetchColumn();

    if ((int)$count === 0) {
        echo "Initializing NeoBank database...\n";

        foreach (['01_schema.sql', '02_data.sql'] as $file) {
            $path = '/var/www/html/database/' . $file;
            $sql = file_get_contents($path);

            if ($sql === false) {
                throw new RuntimeException("Cannot read $file");
            }

            $sql = preg_replace(
                '/^\s*(BEGIN|COMMIT);\s*$/mi',
                '',
                $sql
            );

            $pdo->exec($sql);
            echo "$file completed.\n";
        }

        // Replace publicly known demo administrator password
        $password = getenv('ADMIN_PASSWORD')
            ?: bin2hex(random_bytes(32));

        $stmt = $pdo->prepare(
            "UPDATE users SET password_hash = ? WHERE role = 'ADMIN'"
        );
        $stmt->execute([password_hash($password, PASSWORD_DEFAULT)]);

        $pdo->commit();
        echo "Database initialized successfully.\n";
    } else {
        $pdo->commit();
        echo "Existing database detected. Initialization skipped.\n";
    }
} catch (Throwable $e) {
    if ($pdo->inTransaction()) {
        $pdo->rollBack();
    }

    error_log("Database initialization failed: " . $e->getMessage());
    exit(1);
}
PHP

EXPOSE 80

CMD ["sh", "-c", "php /usr/local/bin/init-db.php && exec apache2-foreground"]