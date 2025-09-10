FROM python:3.11-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential curl ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app /app/app
COPY protos /app/protos
RUN python -m grpc_tools.protoc -I/app/protos \
    --python_out=/app/app/gen --grpc_python_out=/app/app/gen \
    /app/protos/demo.proto
ENV PYTHONUNBUFFERED=1
ENV PYTHONPATH="/app/app:/app/app/gen"
EXPOSE 8080
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080"]
