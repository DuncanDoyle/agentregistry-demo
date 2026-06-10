FROM python:3.12-slim

WORKDIR /app

RUN pip install poetry==1.8.5 && \
    poetry config virtualenvs.create false

COPY pyproject.toml poetry.lock* ./
RUN poetry install --only main --no-interaction

COPY myagent/ ./myagent/

ENV GOOGLE_GENAI_USE_VERTEXAI=false

# "." tells ADK to scan the working directory for agent packages (finds myagent/).
# Passing "myagent" instead would tell ADK to look *inside* myagent/ for sub-agents,
# which finds nothing and results in an empty /list-apps.
CMD ["adk", "api_server", "--host", "0.0.0.0", "--port", "8080", "."]
