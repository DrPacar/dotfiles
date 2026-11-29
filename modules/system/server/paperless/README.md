# Paperless-ngx Document Management (`server.paperless`)

Host-agnostic, production-hardened Paperless-ngx module with multi-host reverse proxy support, tuned OCR/archive defaults, optional Apache Tika + Gotenberg Office/E-Mail parsing, automatic PostgreSQL detection, resource isolation, scheduled exports, watchdog recovery, and CLI tooling (`paperless-ctl`).

## Highlights

- **Multi-domain Proxy Support:** Automatically builds `PAPERLESS_ALLOWED_HOSTS` and `PAPERLESS_CSRF_TRUSTED_ORIGINS` from `server.domain`, `server.tailscaleDomain`, `networking.hostName`, `subdomain`, and `aliases` (`X-Forwarded-Host` / `X-Forwarded-Proto` enabled).
- **Database (`database.engine = "auto"`):** Automatically configures local PostgreSQL (`services.paperless.database.createLocally`) when PostgreSQL is already active on the host, or SQLite on standalone hosts.
- **Office & E-Mail Support (`officeSupport.enable = true`):** Integrates local Apache Tika and Gotenberg inside `system-paperless.slice` with bounded memory limits.
- **OCR & Archiving:** Configured for `deu+eng`, `DMY` date parsing, auto-rotation + deskew, balanced `pdfa` image compression (`auto`), `taskWorkers = 2` / `threadsPerWorker = 2`, human-readable archive paths, and consumer duplicate cleanup / OS junk ignore patterns.
- **Reliability & CLI:** Enforces `system-paperless.slice` CPU/IO/Memory caps, scheduled `document_exporter` runs, `paperless-watchdog.timer`, and `paperless-ctl` (`status`, `check`, `export`, `manage`, `logs`), integrated into `server-check`.
