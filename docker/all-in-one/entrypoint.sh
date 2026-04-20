#!/bin/bash
set -e

echo "=========================================="
echo "Street Axis All-in-One Container Starting"
echo "=========================================="

echo "[1/7] Initializing MySQL data directory..."
if [ ! -d "/var/lib/mysql/mysql" ]; then
    echo "  -> Installing MySQL system tables..."
    mariadb-install-db --user=mysql --datadir=/var/lib/mysql || true
fi

echo "[2/7] Starting MySQL temporarily for initialization..."
/usr/bin/mariadbd --defaults-file=/etc/my.cnf.d/my.cnf --user=mysql --datadir=/var/lib/mysql &
MYSQL_PID=$!

echo "[3/7] Waiting for MySQL to be ready..."
for i in {1..30}; do
    if mysqladmin ping -h 127.0.0.1 -P 3306 --silent 2>/dev/null; then
        echo "  -> MySQL is ready!"
        break
    fi
    if [ -S /run/mysqld/mysqld.sock ]; then
        if mysqladmin ping --socket=/run/mysqld/mysqld.sock --silent 2>/dev/null; then
            echo "  -> MySQL is ready (socket)!"
            break
        fi
    fi
    echo "  -> Waiting for MySQL... ($i/30)"
    sleep 2
done

echo "[4/7] Loading timezone data into MySQL..."
if [ -f "/usr/share/zoneinfo/posix/Asia/Shanghai" ]; then
    mariadb -u root --socket=/run/mysqld/mysqld.sock mysql < <(echo "LOAD DATA LOCAL INFILE '/usr/share/zoneinfo/posix/Asia/Shanghai' INTO TABLE time_zone_name FIELDS TERMINATED BY '\t' LINES TERMINATED BY '\n';" 2>/dev/null) || true
fi
mariadb-tzinfo-to-sql /usr/share/zoneinfo | mariadb -u root --socket=/run/mysqld/mysqld.sock mysql 2>/dev/null || echo "  -> Timezone data may already exist"

echo "[5/7] Initializing database..."
if [ -f "/docker-init/init-db.sql" ]; then
    echo "  -> Running initialization SQL..."
    mariadb -u root --socket=/run/mysqld/mysqld.sock < /docker-init/init-db.sql || echo "  -> Database may already exist"
fi

echo "[6/7] Running database migrations..."
cd /app

export RAILS_ENV=${RAILS_ENV:-development}
export REDIS_URL=${REDIS_URL:-redis://127.0.0.1:6379/0}
export SECRET_KEY_BASE=${SECRET_KEY_BASE:-development_secret_key_base}

unset DATABASE_URL

bundle exec rake db:create || echo "  -> Database may already exist"
bundle exec rake db:migrate || echo "  -> Migration completed with warnings"
bundle exec rake db:seed || echo "  -> Seed completed with warnings"

echo "[7/7] Stopping temporary MySQL instance..."
mysqladmin -u root --socket=/run/mysqld/mysqld.sock shutdown 2>/dev/null || true
kill $MYSQL_PID 2>/dev/null || true
sleep 2

echo "Preparing directories..."
mkdir -p /run/mysqld
chown mysql:mysql /run/mysqld
chmod 755 /run/mysqld

mkdir -p /run/nginx
chown nginx:nginx /run/nginx

mkdir -p /app/storage /app/tmp/pids /app/tmp/cache /app/log
mkdir -p /var/log/supervisor

echo "=========================================="
echo "Initialization complete. Starting services..."
echo "=========================================="

exec "$@"
