FROM python:3.12-slim

WORKDIR /app

RUN pip install "mcp[cli]==1.9.4"

COPY myecho/ ./myecho/

CMD ["python", "-m", "myecho.server"]
