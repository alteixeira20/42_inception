#!/bin/sh
set -eu

PASSWORD_FILE=/run/secrets/ftp_password
UPLOAD_DIR=/srv/wordpress/wp-content/uploads

if [ ! -s "$PASSWORD_FILE" ]; then
    echo "[ftp] Missing or empty FTP password secret" >&2
    exit 1
fi

if [ ! -s /run/secrets/tls_cert ] ||
   [ ! -s /run/secrets/tls_key ]; then
    echo "[ftp] Missing TLS credentials" >&2
    exit 1
fi

if [ ! -d /srv/wordpress/wp-content ]; then
    echo "[ftp] WordPress volume is not initialized" >&2
    exit 1
fi

# Validate effective permissions as ftpuser, not root.
# Root can bypass ordinary file permission restrictions.
if su -s /bin/sh ftpuser -c 'test -w /srv/wordpress/wp-config.php'; then
    echo "[ftp] Security violation: FTP account can modify WordPress configuration" >&2
    exit 1
fi

ftp_password=$(cat "$PASSWORD_FILE")
printf 'ftpuser:%s\n' "$ftp_password" | chpasswd
unset ftp_password

# Preserve WordPress ownership and restrict FTP writes to uploads.
mkdir -p "$UPLOAD_DIR"

# Grant FTP access to the uploads root only.
# New children inherit this default ACL; existing nested files are untouched.
setfacl -m u:ftpuser:rwx "$UPLOAD_DIR"
setfacl -m d:u:ftpuser:rwx "$UPLOAD_DIR"

echo "[ftp] FTPS initialized with uploads-only write permissions"

exec "$@"
