FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . /app
ENV PORT=8080 \
    AI_SVC=http://ai-svc:8080 \
    GOOGLE_GENAI_USE_VERTEXAI=true
EXPOSE 8080
CMD ["python", "main.py"]
