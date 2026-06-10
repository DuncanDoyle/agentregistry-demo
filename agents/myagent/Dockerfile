FROM python:3.12-slim

WORKDIR /app

RUN pip install poetry==1.8.5 && \
    poetry config virtualenvs.create false

COPY pyproject.toml poetry.lock* ./
RUN poetry install --without dev --no-interaction

COPY myagent/ ./myagent/

ENV GOOGLE_GENAI_USE_VERTEXAI=false

CMD ["adk", "api_server", "--host", "0.0.0.0", "--port", "8080", "myagent"]
