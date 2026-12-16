# Business Central Agents

This demo pairs Dynamics 365 Business Central 28 on-premises with a local Python worker and a browser-based review portal. The worker reads a customer's account figures and drafts a comment. A reviewer approves the note before Business Central saves it to the customer record.

Start with the [setup and demo guide](worker/README.md) for BC280 configuration, AL publishing in Visual Studio Code, model-provider settings, and running the portal at `http://127.0.0.1:8000/`.

| Location | Purpose |
| --- | --- |
| [`AgentTablesAndAPIs.al`](AgentTablesAndAPIs.al) | Business Central records, APIs, permissions, and approval logic |
| [`AgentEventsAndWorkbench.al`](AgentEventsAndWorkbench.al) | BC task scheduling, worker webhooks, and the Workbench |
| [`worker/`](worker/) | Python worker and OpenAI-compatible model integration |
| [`portal/index.html`](portal/index.html) | Local customer ledger and human review queue |

Use [`worker/.env.example`](worker/.env.example) as the template for your local configuration. Keep provider keys in `worker/.env`.
