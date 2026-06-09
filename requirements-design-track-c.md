# AgentRegistry - AgentEvals integretion

> Feed this document to an agentic coding assistant to build an AgentRegistry + AgentEvals demo. Note that creating a full demo as described in this document might not be feasible yet due to lacking featutes in the product.

## 1. Goal
Extend Track B with an integration between AgentRegistry and AgentEvals. 

## 2. Prerequisites
- Everything from Track B
- AgentEvals setup. We have an existing AgentEvals demo here: `/Users/ddoyle/Development/claude/agentevals-blog-demo-claude`


## Requirements/Ideas

### Tracing

It seems that an important feature of AgentRegistry (or KAgent ...) is "Tracing". What I would like to be able to do is that, after I've run an agent deployed to AgentRegistry, I can try out the agent and show the tracing. These traces need to be put into Clickhouse, so they are persistent. In the agentevals-demo I referenced earlier, I already have a full Clickhouse deployment setup, so we can probably use the same approach. The tracing needs to be shown in a UI. I'm not sure if this is the AgentRegistry UI or the Kagent UI, so we need to figure this out.

### AgentEvals integration

#### Select trace as "Golden Dataset"
The eventual idea is that we can select a run from the trace-view and use that as the "Golden Dataset" to evaluate other runs to.

#### Attach evals to Agents in registry
Another idea is to add "AgentEvals output" (evaluations) directly to a deployed agent in AgentRegistry. Somewhat like a GitHub stars systsem. One thing to note here is that entries in AgentRegistry must be seen as "immutable revisions". The evals that we attach to these immmutable revisions are however not guaranteed to be stable. The "problem" is that evaluations of agents can change due to actions out side of the agent. For example, if a new MCP server tool is deployed that is now selected by the agent over the older MCP tools it used, that can change the evaluation outcome. Or, when an agent uses an LLM through a Gateway (e.g. Agentgateway) and the gateway is reconfigured to use a different model (or it simply fails over to a different model), again, the outcome of the evaluation can change. So, instead of GitHub starts, it almost sounds more like an "IMDB review": give it stars, but also explain what the stars are based on, so you're not comparing apples and oranges.