# Seguridad del candidato

Docker Scout 1.19.0, informe del 2026-12-06: 0 críticas, 0 altas, 2 medias, 28 bajas; 13 paquetes afectados de 255 indexados. SBOM SPDX 2.3: 256 entradas incluyendo SPDXRef-DocumentRoot. Imagen 106179539 bytes, linux/amd64, ID sha256:3e351fda7ceb2a7b8aaf7c06515a6a1e573482f7833b07f841c60540b4b318aa. Config.User 1000:1000; variables de Config.Env inspeccionadas sin credenciales visibles. Propietario comunicó CapEff cero, NoNewPrivs 1, healthy y health de proceso OK. Compose publica solo localhost y elimina capacidades.

Medias: CVE-2026-145576 (sqlite3), CVE-2025-45582 (tar), sin arreglo según informe. Simulaciones del propietario indican dependencias de util-linux/liblastlog2 y dpkg respectivamente; no purgar. Aplicabilidad no demostrada. Mantener actualizaciones APT, reescanear con Scout actualizado antes de producción y cuando haya parches. No se comprobó CVE externamente. No hay atestación que vincule imagen a commit exacto. El escaneo no certifica seguridad. Aceptación residual pendiente, limitada al desarrollo local si el propietario la aprueba.

Evidencias: evidence/docker-security-phase01.txt, evidence/docker-sbom-phase01.spdx.json, evidence/docker-image-phase01.json.
