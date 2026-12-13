# DASH API

API REST para exponer las tablas de una base de datos MySQL o MariaDB, con inicio de sesión JWT, permisos por usuario, auditoría y borrado lógico. Es un solo archivo PHP (`api.php`) que funciona en hosting compartido.

Basada en [PHP-CRUD-API](https://github.com/mevdschee/php-crud-api) de Maurits van der Schee. DASH añade: emisión de tokens al iniciar sesión, reglas de acceso, auditoría, bloqueo por intentos fallidos, borrado lógico con alerta por correo y un SDK de JavaScript.

## Requisitos

- PHP 8.4 con `pdo_mysql`, `openssl` y `mbstring`.
- MySQL o MariaDB.
- Composer (para PHPMailer).
- Apache con `mod_rewrite` recomendado. Con otro servidor, bloquea el acceso a todo salvo `api.php` y `swagger.html`.

## Instalación

```bash
composer install --no-dev
cp .env.example .env
php generatekeys.php          # copia JWT_SECRET en .env
mysql tu_base < schema.sql    # si aún no tienes tabla de usuarios
```

Completa en `.env` los datos de la base. Sin un `JWT_SECRET` de 32 caracteres o más, la API responde 500 y no arranca.

## Inicio de sesión

```http
POST api.php/login
{"email": "usuario@dominio.com", "password": "..."}
```

La respuesta incluye `access_token`. Envíalo en todas las demás peticiones:

```http
Authorization: Bearer <token>
```

El usuario se comprueba en la base en cada petición: si lo borras o le quitas el rol de administrador, el efecto es inmediato.

| Endpoint | Uso |
|---|---|
| `POST /login` | Obtener el token |
| `POST /register` | Crear cuenta (solo con `ALLOW_REGISTER=true`) |
| `POST /password` | Cambiar la propia contraseña: `email`, `password`, `newPassword` |
| `GET /me` | Datos del usuario actual |
| `GET /columns` | Estructura de las tablas (solo lectura) |
| `GET /status/ping` | Estado |

## Permisos

Es administrador quien tiene `role = admin` (configurable con `ROLE_COLUMN` y `ADMIN_ROLE`). Si la tabla de usuarios no tiene esa columna, nadie es administrador.

| Recurso | Usuario | Administrador |
|---|---|---|
| Su propia fila en `users` | Leer y editar (no `password`, `email`, `role` ni `deleted_at`) | Todo |
| Otras filas de `users` | Sin acceso | Todo |
| Contraseñas (hash) | Nunca se devuelven | Nunca se devuelven |
| `api_logs` | Sin acceso | Solo lectura |
| `login_attempts` | Sin acceso | Sin acceso |
| Tablas de `ADMIN_TABLES` | Sin acceso | Todo |
| Tablas de `READONLY_TABLES` | Solo lectura | Todo |
| Resto de tablas | Todo | Todo |

> **Importante:** el resto de las tablas queda abierto a cualquier usuario autenticado. Para que cada uno vea solo lo suyo, añade a esas tablas una columna de propietario (por ejemplo `user_id`) y pon `OWNER_COLUMN=user_id`. La API la rellena al crear y filtra por ella al leer, editar y borrar. Las tablas que no tengan la columna no se filtran.

## Uso de los recursos

| Petición | Acción |
|---|---|
| `GET /records/{tabla}` | Listar |
| `GET /records/{tabla}/{id}` | Ver un registro |
| `POST /records/{tabla}` | Crear |
| `PUT /records/{tabla}/{id}` | Actualizar solo los campos enviados |
| `PATCH /records/{tabla}/{id}` | **Sumar** a campos numéricos (no reemplaza) |
| `DELETE /records/{tabla}/{id}` | Borrar |

Parámetros: `filter=nombre,eq,Juan` (también `cs`, `sw`, `lt`, `gt`, `in`, `is`), `order=id,desc`, `page=1,20`, `include=id,nombre`, `join=otra_tabla`.

## Contraseñas

Al escribir en `users`, la contraseña se valida (mínimo `PASSWORD_MIN_LENGTH`, 12 por defecto) y se cifra. Envíala en texto plano sobre HTTPS; no envíes hashes.

## Borrado lógico

En las tablas con columna `deleted_at`, `DELETE` guarda la fecha en lugar de eliminar, y los registros borrados dejan de aparecer en lecturas, ediciones y uniones, también para administradores. Para restaurar uno, vacía `deleted_at` en la base. Un usuario borrado no puede iniciar sesión. Con SMTP configurado se envía una alerta.

## Auditoría

Cada alta, cambio y borrado se guarda en `api_logs` (usuario, operación, tabla, id y datos). Las contraseñas y los tokens se guardan como `***`. Con `LOG_TRANSACTIONS=true` se escribe además una línea por operación en `LOG_FILE`.

## Bloqueo de inicio de sesión

Tras `LOGIN_MAX_ATTEMPTS` fallos (3) para una cuenta desde una IP, se bloquea durante `LOGIN_LOCKOUT_TIME` segundos (900). Una IP con diez veces ese número de fallos entre varias cuentas también se bloquea. Detrás de un proxy, todas las peticiones pueden llegar con la misma IP.

## Documentación interactiva

Con `APP_ENV=development` o `ENABLE_OPENAPI=true`, abre `swagger.html`. El modo `development` muestra además errores detallados: no lo uses en producción.

## Pruebas

```bash
composer install
tests/probar.sh
```

Levanta una MariaDB temporal y un servidor PHP local, comprueba los permisos, el borrado, el bloqueo y el SDK, y lo cierra todo. No toca tus bases.

## Actualizar desde la versión 1.1

1. Sustituye `api.php` y `dash-api-sdk.js`.
2. Comprueba que `JWT_SECRET` tiene 32 caracteres o más.
3. Para tener administradores: `ALTER TABLE users ADD COLUMN role VARCHAR(20) NOT NULL DEFAULT 'user';`
4. Cambios de comportamiento: los usuarios normales ya no ven la tabla `users` completa; `DELETE` con `deleted_at` ahora funciona; el SDK ya no filtra las respuestas por defecto.
5. Si versiones anteriores estuvieron en línea: pide cambiar las contraseñas, cambia `JWT_SECRET` y borra las contraseñas que hayan quedado en `api_logs`.

El SDK se documenta en [sdk-readme.md](sdk-readme.md). Licencia en [LICENSE](LICENSE).

---
DASH API - Powered by César Rojas Basado en PHP CRUD API de Maurits van der Schee: maurits@vdschee.nl
