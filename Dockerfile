FROM ghcr.io/astral-sh/uv:0.13@sha256:492bbd8e3e2c99944a4c1d7b27710e89394d969552b744997797029223094c09 AS uv
FROM python:3.14-slim@sha256:03d49e06b761277805c529646a538515c22d7b1e2240fc62b704b0e027a2ae2e AS python

FROM python AS dependencies
COPY --from=uv /uv /usr/local/bin/uv
ENV UV_PYTHON_DOWNLOADS=never UV_NO_CACHE=1
WORKDIR /app
COPY pyproject.toml uv.lock README.md ./
RUN uv sync --locked --no-dev --no-install-project

FROM dependencies AS test
RUN uv sync --locked --no-install-project
COPY tablerito/ tablerito/
COPY tests/ tests/
ENV ENVIRONMENT=development TABLERITO_LOG_FILE=""
CMD ["/app/.venv/bin/python", "-m", "pytest", "-q"]

FROM python AS runtime
ENV PATH="/app/.venv/bin:${PATH}" \
    PYTHONPATH=/app \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ENVIRONMENT=development \
    TABLERITO_LOG_FILE="" \
    PORT=8080
RUN groupadd --gid 10001 tablerito \
    && useradd --uid 10001 --gid tablerito --no-create-home --shell /usr/sbin/nologin tablerito \
    && install -d -o tablerito -g tablerito /var/lib/tablerito/attachments
COPY --from=dependencies /app/.venv /app/.venv
COPY tablerito/ /app/tablerito/

WORKDIR /var/lib/tablerito
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --start-period=30s --retries=3 \
    CMD ["python", "-c", "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:' + os.environ['PORT'] + '/healthz', timeout=2).close()"]
CMD ["python", "-m", "tablerito"]
