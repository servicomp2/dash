#!/usr/bin/env bash
# Pruebas de DASH API contra una MariaDB temporal (solo socket, sin red) y el
# servidor integrado de PHP. Requiere: mariadb, php, curl, node y "composer install".
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VENDOR_DIR=${VENDOR_DIR:-$REPO/vendor}
PORT=${PORT:-8767}
[ -f "$VENDOR_DIR/autoload.php" ] || { echo "Falta vendor/: ejecuta composer install"; exit 2; }
if curl -s -o /dev/null "http://127.0.0.1:$PORT/"; then echo "El puerto $PORT está ocupado; usa PORT=otro"; exit 2; fi

W=$(mktemp -d)
DBPID=""; PHPPID=""
limpiar() {
  [ -n "$PHPPID" ] && kill "$PHPPID" 2>/dev/null
  [ -n "$DBPID" ] && kill "$DBPID" 2>/dev/null
  wait 2>/dev/null
  rm -rf "$W"
}
trap limpiar EXIT

mkdir "$W/app"
cp "$REPO/api.php" "$REPO/dash-api-sdk.js" "$W/app/"
cp -r "$VENDOR_DIR" "$W/app/vendor"

mariadb-install-db --no-defaults --datadir="$W/db" --auth-root-authentication-method=normal >/dev/null 2>&1
mariadbd --no-defaults --datadir="$W/db" --socket="$W/m.sock" --skip-networking >"$W/db.log" 2>&1 &
DBPID=$!
sql() { mariadb --no-defaults -S "$W/m.sock" -uroot -N -B "$@"; }
for _ in $(seq 1 60); do sql -e 'select 1' >/dev/null 2>&1 && break; sleep 0.5; done

PASS="Prueba-123456"
HASH=$(php -r 'echo password_hash($argv[1], PASSWORD_DEFAULT);' "$PASS")
sql -e "CREATE DATABASE t; CREATE USER 'u'@'localhost' IDENTIFIED BY 'p'; GRANT ALL ON t.* TO 'u'@'localhost';"
sql t < "$REPO/schema.sql"
sql t <<SQL
CREATE TABLE notas (id INT AUTO_INCREMENT PRIMARY KEY, texto VARCHAR(100), veces INT NOT NULL DEFAULT 0, user_id INT NULL, deleted_at DATETIME NULL, FOREIGN KEY (user_id) REFERENCES users(id));
CREATE TABLE ajustes (id INT AUTO_INCREMENT PRIMARY KEY, valor VARCHAR(50));
CREATE TABLE privado (id INT AUTO_INCREMENT PRIMARY KEY, dato VARCHAR(50));
INSERT INTO users (email,password,role) VALUES ('admin@prueba.test','$HASH','admin'),('ana@prueba.test','$HASH','user'),('beto@prueba.test','$HASH','user');
INSERT INTO notas (texto,user_id) VALUES ('de ana',2),('de beto',3);
INSERT INTO ajustes (valor) VALUES ('uno');
INSERT INTO privado (dato) VALUES ('secreto');
SQL

SECRETO=0123456789abcdef0123456789abcdef
entorno() {
  cat > "$W/app/.env" <<ENV
APP_ENV=production
DB_USERNAME=u
DB_PASSWORD=p
DB_DATABASE=t
JWT_SECRET=$1
OWNER_COLUMN=user_id
ADMIN_TABLES=privado
READONLY_TABLES=ajustes
LOGIN_LOCKOUT_TIME=900 # comentario al final
ENV
}
entorno "$SECRETO"
(cd "$W/app" && exec php -d pdo_mysql.default_socket="$W/m.sock" -S "127.0.0.1:$PORT" >"$W/php.log" 2>&1) &
PHPPID=$!
B="http://127.0.0.1:$PORT/api.php"
for _ in $(seq 1 60); do curl -s -o /dev/null "$B" && break; sleep 0.2; done

TOTAL=0; MAL=0
ok() { TOTAL=$((TOTAL+1)); if [ "$2" = "$3" ]; then echo "  bien  $1"; else MAL=$((MAL+1)); echo "  MAL   $1 (esperado: $3 | obtenido: $2)"; [ -n "${BODY:-}" ] && echo "        ${BODY:0:300}"; fi; }
# req <token|-> <método> <ruta> [json]  ->  CODE y BODY
req() {
  local args=(-s -X "$2" -o "$W/body" -w '%{http_code}')
  [ "$1" != "-" ] && args+=(-H "Authorization: Bearer $1")
  [ $# -ge 4 ] && args+=(-H 'Content-Type: application/json' -d "$4")
  CODE=$(curl "${args[@]}" "$B$3"); BODY=$(cat "$W/body")
}
j() { php -r '$d=json_decode($argv[1],true); foreach(explode(".",$argv[2]) as $k){$d=$d[$k]??null;} echo is_array($d)?json_encode($d):$d;' "$BODY" "$1"; }
entrar() { req - POST /login "{\"email\":\"$1\",\"password\":\"${2:-$PASS}\"}"; j access_token; }
tiene() { case "$BODY" in *"$1"*) echo si;; *) echo no;; esac; }

echo "Inicio de sesión"
ADMIN=$(entrar admin@prueba.test); ANA=$(entrar ana@prueba.test); BETO=$(entrar beto@prueba.test)
ok "los tres usuarios obtienen token" "$([ -n "$ADMIN" ] && [ -n "$ANA" ] && [ -n "$BETO" ] && echo si)" si
req - GET /records/notas; ok "sin token no hay acceso" "$CODE" 401
req "${ANA%????}AAAA" GET /records/notas; ok "token alterado rechazado" "$CODE" 403

echo "Usuarios"
req "$ANA" GET /records/users; ok "un usuario solo ve su fila" "$(j records.0.email)/$(j records.1.email)" "ana@prueba.test/"
ok "no se devuelve el hash" "$(tiene password)" no
req "$ADMIN" GET /records/users; ok "el administrador ve a todos" "$(j records.2.email)" beto@prueba.test
ok "tampoco al administrador se le da el hash" "$(tiene password)" no
req "$ANA" GET /records/users/3; ok "no puede leer a otro usuario" "$CODE" 404
req "$ANA" PUT /records/users/3 '{"password":"Robada-123456"}'
ok "no puede cambiar la clave de otro" "$([ -n "$(entrar beto@prueba.test Robada-123456)" ] && echo si || echo no)" no
req "$ANA" PUT /records/users/2 '{"role":"admin","ROLE":"admin","email":"x@x.test","password":"Otra-clave-1234"}'
ok "no puede hacerse administrador ni cambiar correo" "$(sql t -e 'select concat(role,"/",email) from users where id=2')" "user/ana@prueba.test"
ok "su clave no cambia por records" "$([ -n "$(entrar ana@prueba.test)" ] && echo si)" si
req "$ANA" POST /records/users '{"email":"n@prueba.test","password":"Nueva-123456789","role":"admin"}'; ok "no puede crear usuarios" "$CODE" 404
req "$ANA" DELETE /records/users/3; ok "no puede borrar usuarios" "$CODE" 404
req "$ADMIN" POST /records/users '{"email":"caro@prueba.test","password":"corta","role":"user"}'; ok "clave corta rechazada" "$CODE" 422
req "$ADMIN" POST /records/users '{"email":"caro@prueba.test","password":"Clave-de-caro-1","role":"user"}'; ok "el administrador crea usuarios" "$CODE" 200
ok "la clave se guarda cifrada" "$(sql t -e 'select left(password,4) from users where email="caro@prueba.test"')" '$2y$'
ok "el usuario nuevo puede entrar" "$([ -n "$(entrar caro@prueba.test Clave-de-caro-1)" ] && echo si)" si
req "$ANA" POST /password '{"email":"ana@prueba.test","password":"'"$PASS"'","newPassword":"Ana-nueva-clave-1"}'; ok "cambia su propia clave" "$CODE" 200
ok "entra con la clave nueva" "$([ -n "$(entrar ana@prueba.test Ana-nueva-clave-1)" ] && echo si)" si
req - POST /register '{"email":"z@prueba.test","password":"Registro-123456"}'; ok "registro desactivado por defecto" "$([ "$CODE" = 200 ] && echo abierto || echo cerrado)" cerrado

echo "Permisos por tabla"
req "$ANA" GET /records/privado; ok "tabla de administración oculta" "$CODE" 404
req "$ADMIN" GET /records/privado; ok "el administrador sí la ve" "$CODE" 200
req "$ANA" GET /records/ajustes; ok "tabla de solo lectura se lee" "$CODE" 200
req "$ANA" PUT /records/ajustes/1 '{"valor":"x"}'; ok "tabla de solo lectura no se escribe" "$CODE" 404
req "$ANA" GET /records/login_attempts; ok "intentos de acceso inaccesibles" "$CODE" 404
req "$ADMIN" DELETE /records/login_attempts/127.0.0.1; ok "ni el administrador los borra" "$CODE" 404
req "$ANA" PUT /columns/notas '{"name":"otra"}'; ok "no se puede modificar la estructura" "$CODE" 403
req "$ANA" GET /columns; ok "la estructura no muestra tablas vedadas" "$(tiene privado)/$(tiene login_attempts)" no/no

echo "Propietario de cada fila"
req "$ANA" GET /records/notas; ok "solo ve sus notas" "$(j records.0.texto)/$(j records.1.texto)" "de ana/"
req "$ANA" GET /records/notas/2; ok "no lee la nota de otro" "$CODE" 404
req "$ANA" PUT /records/notas/2 '{"texto":"pisada"}'; ok "no edita la nota de otro" "$(sql t -e 'select texto from notas where id=2')" "de beto"
req "$ANA" DELETE /records/notas/2; ok "no borra la nota de otro" "$(sql t -e 'select ifnull(deleted_at,"viva") from notas where id=2')" viva
req "$ANA" POST /records/notas '{"texto":"nueva","user_id":3}'; ok "al crear queda como suya" "$(sql t -e 'select user_id from notas where texto="nueva"')" 2
req "$ANA" PUT /records/notas/1 '{"user_id":3}'; ok "no puede pasar la fila a otro" "$(sql t -e 'select user_id from notas where id=1')" 2
req "$ANA" PATCH /records/notas/1 '{"veces":5}'; ok "PATCH suma" "$(sql t -e 'select veces from notas where id=1')" 5

echo "Borrado lógico"
req "$ANA" DELETE /records/notas/1; ok "DELETE responde 1" "$CODE/$BODY" 200/1
ok "la fila se conserva marcada" "$(sql t -e 'select count(*) from notas where id=1 and deleted_at is not null')" 1
req "$ANA" GET /records/notas/1; ok "ya no se lee por id" "$CODE" 404
req "$ANA" GET /records/notas; ok "ya no sale en la lista" "$(tiene 'de ana')" no
req "$ADMIN" PUT /records/notas/1 '{"texto":"zombi"}'; ok "no se edita una fila borrada" "$(sql t -e 'select texto from notas where id=1')" "de ana"
sql t -e "insert into notas (texto,user_id) values ('a',2),('b',2)"
IDS=$(sql t -e 'select group_concat(id) from notas where texto in ("a","b")')
req "$ANA" DELETE "/records/notas/$IDS"; ok "borrado múltiple" "$CODE/$BODY" "200/[1,1]"
req "$ADMIN" DELETE /records/users/4; ok "borrar un usuario es lógico" "$(sql t -e 'select count(*) from users where id=4 and deleted_at is not null')" 1
ok "el usuario borrado no puede entrar" "$([ -n "$(entrar caro@prueba.test Clave-de-caro-1)" ] && echo si || echo no)" no
sql t -e 'update users set deleted_at=now() where id=3'
req "$BETO" GET /records/notas; ok "su token anterior deja de servir" "$CODE" 401
sql t -e 'update users set deleted_at=null where id=3'

echo "Auditoría"
req "$ANA" GET /records/api_logs; ok "un usuario no la lee" "$CODE" 404
req "$ADMIN" GET /records/api_logs; ok "el administrador la lee" "$CODE" 200
req "$ADMIN" DELETE /records/api_logs/1; ok "nadie la borra" "$CODE" 404
ok "no guarda contraseñas" "$(sql t -e 'select count(*) from api_logs where data like "%Clave-de-caro%" or data like "%Robada%" or data like "%Otra-clave%"')" 0

echo "Bloqueo por intentos fallidos (con los valores por defecto)"
sql t -e 'delete from login_attempts'
for _ in 1 2 3; do entrar beto@prueba.test mala >/dev/null; done
req - POST /login '{"email":"beto@prueba.test","password":"'"$PASS"'"}'; ok "bloquea tras 3 fallos" "$(tiene access_token)/$CODE" no/403
req - POST /login '{"email":"admin@prueba.test","password":"'"$PASS"'"}'; ok "no bloquea otras cuentas" "$CODE" 200
sql t -e 'delete from login_attempts'
for i in $(seq 1 30); do entrar "nadie$i@prueba.test" mala >/dev/null; done
req - POST /login '{"email":"admin@prueba.test","password":"'"$PASS"'"}'; ok "frena el rastreo de muchas cuentas" "$CODE" 403
sql t -e 'update login_attempts set last_attempt = now() - interval 1 hour'
req - POST /login '{"email":"admin@prueba.test","password":"'"$PASS"'"}'; ok "el bloqueo caduca" "$CODE" 200

echo "SDK de JavaScript"
sql t -e 'delete from login_attempts; insert into notas (texto,user_id) values ("sdk",2)'
cp "$W/app/dash-api-sdk.js" "$W/sdk.cjs"
if BASE="$B" SDK="$W/sdk.cjs" timeout 60 node "$REPO/tests/sdk.cjs"; then ok "flujo completo del SDK" bien bien; else BODY=""; ok "flujo completo del SDK" fallo bien; fi

echo "Uniones, registro, documentación y CORS"
entorno "$SECRETO"
ANA=$(entrar ana@prueba.test Ana-nueva-clave-1); ADMIN=$(entrar admin@prueba.test)
req "$ADMIN" GET "/records/notas?join=users"; ok "la unión no entrega hashes (administrador)" "$(tiene '$2y$')/$(tiene ana@prueba.test)" no/si
req "$ANA" GET "/records/notas?join=users"; ok "la unión no expone a otros usuarios" "$(tiene '$2y$')/$(tiene beto@)/$(tiene admin@)" no/no/no
req "$ANA" GET "/records/users?join=notas"; ok "la unión inversa solo trae lo propio" "$(tiene 'de beto')/$(tiene beto@)" no/no
req "$ANA" GET "/records/users?filter=password,sw,%242y"; ok "no se puede filtrar por el hash" "$(tiene ana@prueba.test)/$(tiene beto@)" si/no
CODE=$(curl -s -D "$W/h" -o /dev/null -w '%{http_code}' -X OPTIONS -H 'Origin: http://otra.test' -H 'Access-Control-Request-Method: GET' -H 'Access-Control-Request-Headers: authorization' "$B/records/notas")
ok "CORS admite la cabecera Authorization" "$CODE/$(grep -ciE '^Access-Control-Allow-Headers:.*authorization' "$W/h")" 200/1
entorno "$SECRETO"; printf 'ALLOW_REGISTER=true\nAPP_ENV=development\n' >> "$W/app/.env"
req - POST /register '{"email":"nuevo@prueba.test","password":"Registro-123456","role":"admin"}'; ok "registro cuando se habilita" "$CODE" 200
ok "quien se registra es usuario normal" "$(sql t -e 'select role from users where email="nuevo@prueba.test"')" user
ok "y puede entrar" "$([ -n "$(entrar nuevo@prueba.test Registro-123456)" ] && echo si)" si
req - GET /openapi; ok "documentación en desarrollo" "$CODE/$(tiene login_attempts)" 200/no
entorno "$SECRETO"

echo "Configuración insegura"
entorno corto
req - POST /login '{"email":"admin@prueba.test","password":"'"$PASS"'"}'; ok "no arranca con un JWT_SECRET débil" "$CODE" 500

echo
echo "$((TOTAL-MAL)) de $TOTAL pruebas correctas"
if grep -qE "PHP (Warning|Fatal|Deprecated|Notice)" "$W/php.log"; then echo "Avisos de PHP:"; grep -E "PHP (Warning|Fatal|Deprecated|Notice)" "$W/php.log" | head; MAL=$((MAL+1)); fi
[ "$MAL" -eq 0 ]
