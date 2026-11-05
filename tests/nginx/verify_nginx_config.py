#!/usr/bin/env python3
"""
Static syntax and semantic validator for Inception NGINX configurations.
Validates nginx.conf and conf.d/default.conf against 42 Inception v5.4 specifications.
Ensures correct directive structure, TLS policies, FastCGI parameters, and security rules.
"""

import os
import re
import sys


def read_file(path):
    if not os.path.isfile(path):
        print(f"[FAIL] Configuration file not found: {path}", file=sys.stderr)
        sys.exit(1)
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def strip_comments(content):
    lines = []
    for line in content.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        # Remove inline comment if present outside quotes
        in_quote = False
        quote_char = ""
        clean_chars = []
        for ch in line:
            if ch in ('"', "'"):
                if not in_quote:
                    in_quote = True
                    quote_char = ch
                elif quote_char == ch:
                    in_quote = False
            elif ch == "#" and not in_quote:
                break
            clean_chars.append(ch)
        clean_line = "".join(clean_chars).strip()
        if clean_line:
            lines.append(clean_line)
    return " ".join(lines)


def tokenize(text):
    tokens = []
    current = []
    in_quote = False
    quote_char = ""

    for ch in text:
        if ch in ('"', "'"):
            if not in_quote:
                in_quote = True
                quote_char = ch
            elif quote_char == ch:
                in_quote = False
            current.append(ch)
        elif ch in ("{", "}", ";"):
            if in_quote:
                current.append(ch)
            else:
                if current:
                    tokens.append("".join(current).strip())
                    current = []
                tokens.append(ch)
        elif ch.isspace():
            if in_quote:
                current.append(ch)
            else:
                if current:
                    tokens.append("".join(current).strip())
                    current = []
        else:
            current.append(ch)

    if current:
        tokens.append("".join(current).strip())
    return [t for t in tokens if t]


class ConfigNode:
    def __init__(self, name, args, parent=None):
        self.name = name
        self.args = args
        self.parent = parent
        self.children = []
        self.directives = []

    def find_directives(self, name):
        results = [d for d in self.directives if d[0] == name]
        for child in self.children:
            results.extend(child.find_directives(name))
        return results

    def find_blocks(self, name):
        results = []
        if self.name == name:
            results.append(self)
        for child in self.children:
            results.extend(child.find_blocks(name))
        return results


def parse_tokens(tokens):
    root = ConfigNode("root", [])
    current = root
    i = 0
    while i < len(tokens):
        token = tokens[i]
        if token == "{":
            print(f"[FAIL] Unexpected opening brace at token index {i}", file=sys.stderr)
            sys.exit(1)
        elif token == "}":
            if current.parent is None:
                print(f"[FAIL] Unexpected closing brace at token index {i}", file=sys.stderr)
                sys.exit(1)
            current = current.parent
            i += 1
        else:
            cmd = [token]
            i += 1
            while i < len(tokens) and tokens[i] not in (";", "{", "}"):
                cmd.append(tokens[i])
                i += 1
            if i >= len(tokens):
                print(f"[FAIL] Unexpected EOF while parsing directive: {' '.join(cmd)}", file=sys.stderr)
                sys.exit(1)
            term = tokens[i]
            if term == ";":
                current.directives.append((cmd[0], cmd[1:]))
                i += 1
            elif term == "{":
                child = ConfigNode(cmd[0], cmd[1:], parent=current)
                current.children.append(child)
                current = child
                i += 1
    return root


def run_checks(nginx_conf_path, default_conf_path):
    print("======================================================================")
    print("Inception NGINX Configuration Static & Semantic Validator")
    print("======================================================================")

    nginx_text = read_file(nginx_conf_path)
    default_text = read_file(default_conf_path)

    # 1. Check for absence of em dashes (Unicode code point 0x2014)
    em_dash_char = chr(0x2014)
    for path, content in [(nginx_conf_path, nginx_text), (default_conf_path, default_text)]:
        if em_dash_char in content:
            print(f"[FAIL] Disallowed em dash character found in {path}", file=sys.stderr)
            sys.exit(1)
    print("  [PASS] Clean encoding: No forbidden em dash characters detected.")

    # 2. Tokenize and parse
    clean_nginx = strip_comments(nginx_text)
    clean_default = strip_comments(default_text)

    root_nginx = parse_tokens(tokenize(clean_nginx))
    root_default = parse_tokens(tokenize(clean_default))

    # Validate main nginx.conf settings
    user_dirs = [d for d in root_nginx.directives if d[0] == "user"]
    if not user_dirs or user_dirs[0][1] != ["www-data"]:
        print("[FAIL] nginx.conf must define 'user www-data;'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Process user: Verified 'user www-data;' in nginx.conf.")

    # Check server_tokens off in http block
    http_blocks = root_nginx.find_blocks("http")
    if not http_blocks:
        print("[FAIL] nginx.conf must define an 'http' block", file=sys.stderr)
        sys.exit(1)
    http = http_blocks[0]

    st_dirs = [d for d in http.directives if d[0] == "server_tokens"]
    if not st_dirs or st_dirs[0][1] != ["off"]:
        print("[FAIL] 'server_tokens off;' must be configured in http block", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Information disclosure: 'server_tokens off;' is active.")

    # Check client_max_body_size
    body_dirs = [d for d in http.directives if d[0] == "client_max_body_size"]
    if not body_dirs or body_dirs[0][1] != ["64M"]:
        print("[FAIL] 'client_max_body_size 64M;' should be configured", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Request size limits: 'client_max_body_size 64M;' is configured.")

    # Validate default.conf server blocks
    server_blocks = root_default.find_blocks("server")
    if not server_blocks:
        print("[FAIL] default.conf must define at least one 'server' block", file=sys.stderr)
        sys.exit(1)
    server = server_blocks[0]

    # Check listen directives
    listen_dirs = [d for d in server.directives if d[0] == "listen"]
    if not listen_dirs:
        print("[FAIL] No listen directive found in server block", file=sys.stderr)
        sys.exit(1)

    port_443_found = False
    for _, args in listen_dirs:
        arg_str = " ".join(args)
        if "80" in arg_str.split():
            print("[FAIL] Disallowed port 80 found in listen directive: " + arg_str, file=sys.stderr)
            sys.exit(1)
        if "443" in arg_str and "ssl" in arg_str:
            port_443_found = True

    if not port_443_found:
        print("[FAIL] Server block must listen on port 443 with SSL enabled", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Port restrictions: Server block listens exclusively on port 443 with SSL.")

    # Check server_name
    sn_dirs = [d for d in server.directives if d[0] == "server_name"]
    if not sn_dirs or "paalexan.42.fr" not in sn_dirs[0][1]:
        print("[FAIL] 'server_name paalexan.42.fr;' required", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Domain configuration: 'server_name paalexan.42.fr;' verified.")

    # Check document root
    root_dirs = [d for d in server.directives if d[0] == "root"]
    if not root_dirs or root_dirs[0][1] != ["/var/www/html"]:
        print("[FAIL] Document root must be '/var/www/html'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Document root: Set to '/var/www/html' matching WordPress volume.")

    # Check TLS protocols
    proto_dirs = [d for d in server.directives if d[0] == "ssl_protocols"]
    if not proto_dirs:
        print("[FAIL] ssl_protocols directive missing", file=sys.stderr)
        sys.exit(1)
    protos = proto_dirs[0][1]
    if "TLSv1.2" not in protos or "TLSv1.3" not in protos:
        print("[FAIL] ssl_protocols must include both TLSv1.2 and TLSv1.3", file=sys.stderr)
        sys.exit(1)
    for forbidden in ["SSLv2", "SSLv3", "TLSv1", "TLSv1.0", "TLSv1.1"]:
        if forbidden in protos:
            print(f"[FAIL] Disallowed obsolete protocol {forbidden} found in ssl_protocols", file=sys.stderr)
            sys.exit(1)
    print(f"  [PASS] TLS Protocols: Enforced {' '.join(protos)}; all obsolete versions rejected.")

    # Check TLS certificate and key paths
    cert_dirs = [d for d in server.directives if d[0] == "ssl_certificate"]
    key_dirs = [d for d in server.directives if d[0] == "ssl_certificate_key"]
    if not cert_dirs or cert_dirs[0][1] != ["/run/secrets/tls_cert"]:
        print("[FAIL] ssl_certificate must point to '/run/secrets/tls_cert'", file=sys.stderr)
        sys.exit(1)
    if not key_dirs or key_dirs[0][1] != ["/run/secrets/tls_key"]:
        print("[FAIL] ssl_certificate_key must point to '/run/secrets/tls_key'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] TLS Credential paths: /run/secrets/tls_cert and /run/secrets/tls_key verified.")

    # Check location blocks
    locations = server.find_blocks("location")
    server_locs = [child for child in server.children if child.name == "location"]

    # Front-controller /
    root_loc = [loc for loc in locations if loc.args == ["/"]]
    if not root_loc:
        print("[FAIL] Root location '/' missing", file=sys.stderr)
        sys.exit(1)
    tf = [d for d in root_loc[0].directives if d[0] == "try_files"]
    if not tf or tf[0][1] != ["$uri", "$uri/", "/index.php?$args"]:
        print("[FAIL] Front controller try_files must be '$uri $uri/ /index.php?$args'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] WordPress front controller: 'try_files $uri $uri/ /index.php?$args;' verified.")

    # PHP location
    php_loc = [loc for loc in locations if any("php" in arg for arg in loc.args)]
    if not php_loc:
        print("[FAIL] PHP handling location block missing", file=sys.stderr)
        sys.exit(1)
    main_php = None
    for loc in php_loc:
        if loc.args == ["~", "\\.php$"]:
            main_php = loc
            break
    if not main_php:
        print("[FAIL] Primary PHP location '~ \\.php$' not found", file=sys.stderr)
        sys.exit(1)

    # Check FastCGI directives
    fpass = [d for d in main_php.directives if d[0] == "fastcgi_pass"]
    if not fpass or fpass[0][1] != ["wordpress:9000"]:
        print("[FAIL] fastcgi_pass must target 'wordpress:9000'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] FastCGI destination: 'fastcgi_pass wordpress:9000;' verified.")

    ftry = [d for d in main_php.directives if d[0] == "try_files"]
    if not ftry or ftry[0][1] != ["$uri", "=404"]:
        print("[FAIL] PHP block must enforce 'try_files $uri =404;' for execution safety", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Script execution boundary: 'try_files $uri =404;' guards FastCGI dispatch.")

    fparams = [d for d in main_php.directives if d[0] == "fastcgi_param"]
    fparams_dict = {d[1][0]: d[1][1] for d in fparams if len(d[1]) >= 2}
    if "SCRIPT_FILENAME" not in fparams_dict or fparams_dict["SCRIPT_FILENAME"] != "$document_root$fastcgi_script_name":
        print("[FAIL] FastCGI param SCRIPT_FILENAME must be '$document_root$fastcgi_script_name'", file=sys.stderr)
        sys.exit(1)
    if "HTTPS" not in fparams_dict or fparams_dict["HTTPS"] != "on":
        print("[FAIL] FastCGI param HTTPS must be set to 'on'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] FastCGI parameters: SCRIPT_FILENAME and HTTPS properly defined.")

    # Check upload execution prevention
    upload_loc = [loc for loc in locations if any("uploads" in arg for arg in loc.args)]
    if not upload_loc:
        print("[FAIL] No location denying execution in /wp-content/uploads/ found", file=sys.stderr)
        sys.exit(1)
    upload_deny = [d for d in upload_loc[0].directives if d[0] == "deny" and d[1] == ["all"]]
    if not upload_deny:
        print("[FAIL] Uploads PHP location must contain 'deny all;'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Upload hardening: PHP execution in wp-content/uploads/ denied.")

    # Check hidden file access denial
    dot_loc = [loc for loc in locations if any("/\\." in arg for arg in loc.args)]
    if not dot_loc:
        print("[FAIL] Hidden files location block 'location ~ /\\.' missing", file=sys.stderr)
        sys.exit(1)
    dot_deny = [d for d in dot_loc[0].directives if d[0] == "deny" and d[1] == ["all"]]
    if not dot_deny:
        print("[FAIL] Hidden files location must contain 'deny all;'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Hidden-file protection: Direct access to dotfiles (e.g. .git, .env) denied.")

    # Check sensitive files denial (wp-config.php and database backups)
    wp_cfg_loc = [loc for loc in locations if any("wp-config" in arg for arg in loc.args)]
    if not wp_cfg_loc:
        print("[FAIL] Location protecting wp-config.php missing", file=sys.stderr)
        sys.exit(1)
    cfg_deny = [d for d in wp_cfg_loc[0].directives if d[0] == "deny" and d[1] == ["all"]]
    if not cfg_deny:
        print("[FAIL] wp-config location must contain 'deny all;'", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Configuration disclosure protection: Direct access to wp-config.php denied.")

    # STRICT ORDERING CHECKS: Ensure security deny blocks precede generic PHP block
    php_idx = server_locs.index(main_php)
    upload_idx = server_locs.index(upload_loc[0])
    wp_cfg_idx = server_locs.index(wp_cfg_loc[0])
    dot_idx = server_locs.index(dot_loc[0])

    if upload_idx > php_idx:
        print("[FAIL] Regex ordering violation: Upload hardening location must appear before PHP FastCGI location", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Regex evaluation order: Upload restriction precedes generic PHP location.")

    if wp_cfg_idx > php_idx:
        print("[FAIL] Regex ordering violation: wp-config protection location must appear before PHP FastCGI location", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Regex evaluation order: wp-config.php restriction precedes generic PHP location.")

    if dot_idx > php_idx:
        print("[FAIL] Regex ordering violation: Dotfiles restriction must appear before PHP FastCGI location", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Regex evaluation order: Dotfiles restriction precedes generic PHP location.")

    # Check static assets caching and security headers
    static_loc = [loc for loc in locations if any("css" in arg and "js" in arg for arg in loc.args)]
    if not static_loc:
        print("[FAIL] Static asset caching location block missing", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Static assets routing: Dedicated location block for CSS/JS/images verified.")

    static_headers = [d[1] for d in static_loc[0].directives if d[0] == "add_header"]
    has_nosniff = any("nosniff" in " ".join(args) for args in static_headers)
    has_sameorigin = any("SAMEORIGIN" in " ".join(args) for args in static_headers)
    if not (has_nosniff and has_sameorigin):
        print("[FAIL] Static asset location must preserve security headers (nosniff, SAMEORIGIN) when overriding add_header", file=sys.stderr)
        sys.exit(1)
    print("  [PASS] Static assets security: Security headers explicitly preserved in static location.")

    print("======================================================================")
    print("Static & Semantic Configuration Check PASSED successfully!")
    print("======================================================================")


if __name__ == "__main__":
    base_dir = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    nginx_conf = os.path.join(base_dir, "srcs", "requirements", "nginx", "conf", "nginx.conf")
    default_conf = os.path.join(base_dir, "srcs", "requirements", "nginx", "conf", "default.conf")
    run_checks(nginx_conf, default_conf)
