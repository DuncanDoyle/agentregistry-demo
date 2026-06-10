# RFE: Registry-as-MCP-Server Demo

**Status:** Out of scope for the current demo iteration. Captured here for future planning.

## Goal

Expose the AgentRegistry catalog as an MCP server endpoint so AI assistants and agents can discover and invoke registered agents directly via the MCP protocol — without a human-facing UI.

## Motivation

The current demo shows a human-driven workflow: log into the UI, browse the catalog, click to deploy, open the chat panel. The registry-as-MCP-server pattern makes the catalog machine-accessible: an LLM can query "what agents are available?" and invoke them, turning AgentRegistry into a capability-discovery layer for multi-agent workflows.

## Proposed Architecture

```
LLM (Claude / Gemini / GPT)
  │  MCP protocol
  ▼
AgentRegistry MCP endpoint   ← new; serves tool list + invocation
  │  REST / gRPC
  ▼
AgentRegistry catalog backend
  │
  ├── myagent (deployed on kagent)
  └── myecho-mcp (deployed on kagent)
```

## Open Questions

1. Does agentregistry-enterprise already expose an MCP endpoint? Check `/.well-known/mcp` or `/mcp` on port 12121.
2. What authentication does the MCP endpoint use — same OIDC as the REST API?
3. Which MCP transport is supported: HTTP SSE, streamable HTTP, or stdio?

## Proposed Demo Steps

1. Configure `mcp` CLI or Claude Desktop to point at the AgentRegistry MCP endpoint.
2. Ask the LLM: "What agents are available in the registry?"
3. Ask the LLM: "Roll a dice for me." — LLM discovers myagent via catalog, invokes it, returns result.
4. Show traces in AgentRegistry UI for the LLM-initiated invocation.
