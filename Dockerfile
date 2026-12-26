FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8080

WORKDIR /app

# qiskit-aer wheels link against OpenMP (libgomp).
RUN apt-get update \
    && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY optimizer/requirements.txt /app/optimizer/requirements.txt
RUN pip install --no-cache-dir -r /app/optimizer/requirements.txt

COPY optimizer/ /app/optimizer/
COPY web/ /app/web/

EXPOSE 8080

CMD ["sh", "-c", "exec python web/server.py --host 0.0.0.0 --port ${PORT:-8080}"]
