# Simple OnPrem Agent

This demo lets a reviewer request a customer account check, read the agent's reasoning, and approve a proposed comment in a local web portal. Business Central owns the customer data, task status, and approved comments. The Python worker reads the assigned customer's financial fields, drafts a proposal using an LLM, and sends the result back to Business Central for human review.

## 1. Prepare Business Central

The demo uses **Dynamics 365 Business Central 28 on-premises**, an IIS web client, the **CRONUS International Ltd.** demonstration company, and Windows authentication. Run the worker on the Business Central server computer because the AL extension sends its webhook to `127.0.0.1`. For a fresh installation, follow [Microsoft's demo environment setup](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/deployment/deploy-demonstration-environment).

Open the [Business Central web client](http://localhost:8080/BC280/) and confirm you can sign in and open **CRONUS International Ltd.** The examples use the instance name `BC280`. If yours differs, use your instance name and ports in the URLs, [`.vscode/launch.json`](../.vscode/launch.json), and `worker/.env`.

| Endpoint | Purpose |
| --- | --- |
| `http://localhost:8080/BC280/` | BC web client for administration and the optional AL Workbench |
| `http://localhost:7049/BC280` | Developer service for downloading AL symbols and publishing from VS Code |
| `http://localhost:7048/BC280` | OData and API service that the worker uses to read and update BC records |
| `http://127.0.0.1:8000/` | Local worker and reviewer portal |
| `http://127.0.0.1:8000/webhook/task` | Webhook that Business Central calls when it schedules a task |

Check these values on the local `BC280` server instance. An administrator can inspect `CustomSettings.config` or change settings with `Set-NAVServerConfiguration` in the **Business Central Administration Shell**. Restart the instance when required after changing server settings. [Microsoft server configuration guide](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/administration/configure-server-instance)

| Server setting | Local demo value |
| --- | --- |
| `ClientServicesCredentialType` | `Windows` |
| `DeveloperServicesEnabled` | `true` |
| `DeveloperServicesPort` | `7049` |
| `DeveloperServicesSSLEnabled` | `false` for the local HTTP launch configuration |
| `ODataServicesEnabled` | `true` |
| `ODataServicesV4EndpointEnabled` | `true` |
| `ODataServicesPort` | `7048` |
| `ODataServicesSSLEnabled` | `false` for the local HTTP API URL |
| `ApiServicesEnabled` | `true` |
| `EnableTaskScheduler` | `true` |
| `NavHttpClientAntiSSRFEnabled` | `true` |
| `NavHttpClientAntiSSRFAllowedAddresses` | A JSON array containing `127.0.0.1`, such as `["127.0.0.1"]` |

Use this command in the Administration Shell to change a setting. Substitute the key and value from the table for each setting you need to change, then restart the instance when required.

```powershell
Set-NAVServerConfiguration -ServerInstance BC280 -KeyName DeveloperServicesEnabled -KeyValue 'true'
```

The loopback allowlist lets BC's AL `HttpClient` send webhooks to this worker while keeping anti-SSRF validation enabled. Preserve any entries already required by your instance. [Microsoft API setup](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/api-reference/v2.0/enabling-apis-for-dynamics-nav) · [Microsoft AL HttpClient settings](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/developer/devenv-httpclient)

## 2. Publish the AL extension from VS Code

1. Install **Visual Studio Code** and Microsoft's **AL Language** extension (`ms-dynamics-smb.al`). Open the `SimpleOnPremAgent` folder in VS Code. This folder contains [`app.json`](../app.json) and the AL source.
2. Press **Ctrl+Shift+P**, run **AL: Download Symbols**, and choose **Local BC280** if prompted. The AL extension downloads the required BC28 symbols into `.alpackages`.
3. In **Run and Debug**, select **Local BC280** and press **Ctrl+F5** to build and publish without debugging. **F5** builds, publishes, and starts the AL debugger. The launch profile uses Windows authentication, port `7049`, and **Simple Agent Workbench** (page `50102`) as the startup page.
4. Confirm publishing succeeded in the **AL** output channel. In the BC web client, check that **Simple OnPrem Agent** appears in **Extension Management**.

The manifest targets **OnPrem**, AL runtime **17.0**, and application/platform version **28.0.0.0**. [VS Code launch settings](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/developer/devenv-json-launch-file) · [AL development shortcuts](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/developer/devenv-keyboard-shortcuts)

## 3. Enable the webhook and assign permissions

1. In Business Central, use **Alt+Q** to find **Extension Management**. Select **Simple OnPrem Agent**, choose **Configure**, and enable **Allow HttpClient Requests**. This allows the extension to send task webhooks. [Microsoft HttpClient extension settings](https://learn.microsoft.com/en-us/dynamics365/business-central/dev-itpro/developer/methods-auto/httpclient/httpclient-send-method)
2. Open **Users** in BC and select the Windows account that runs the worker. In **User Permission Sets**, assign **Simple Agent Worker** and **Simple Agent Reviewer** for **CRONUS International Ltd.** The reviewer set's ID is `SIMPLE AGENT REVIEW`. The account also needs its normal BC sign-in and company access. [Microsoft permission assignment guide](https://learn.microsoft.com/en-us/dynamics365/business-central/ui-define-granular-permissions)

The worker set grants API access to read customer financials and update tasks. The reviewer set grants access to submit tasks, review proposals, read customer comments, and apply an approved comment. The portal uses both sets because it sends requests through the worker's Windows identity. Run `whoami` in the worker terminal to check that identity. For this demo it was `LINUS\LINZS`. BC records portal actions under that account.

## 4. Install the Python worker

The demo was tested with Windows Python 3.11. Run these commands in PowerShell under the BC user configured above. The worker authenticates to BC using the current Windows session through `requests-negotiate-sspi`.

```powershell
Set-Location 'C:\Users\linzs\Projects\SimpleOnPremAgent\worker'
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
if (-not (Test-Path -LiteralPath .env)) { Copy-Item .env.example .env }
```

If `python` opens a Microsoft Store alias or points to another installation, use the installed executable to create the virtual environment. This demo used `$env:LOCALAPPDATA\Programs\Python\Python311\python.exe`. The commands run the virtual environment executables directly, so PowerShell activation is optional.

## 5. Configure the LLM

Open `worker/.env`. Keep the worker and BC settings aligned with the ports and company from step 1.

```dotenv
AGENT_HOST=127.0.0.1
AGENT_PORT=8000
BC_SERVER=http://localhost:7048/BC280
BC_COMPANY_NAME=CRONUS International Ltd.
```

For the Groq setup verified in this demo, use the following values and replace `your_groq_api_key_here` with your own Groq key. [Groq OpenAI-compatible endpoint](https://console.groq.com/docs/openai) · [Groq Qwen model](https://console.groq.com/docs/model/qwen/qwen3.8-27b)

```dotenv
LLM_BASE_URL=https://api.groq.com/openai/v1
LLM_API_KEY=your_groq_api_key_here
LLM_MODEL=qwen/qwen3.8-27b
```

[`.env.example`](.env.example) contains an OpenRouter example. When switching providers, change the base URL, key, and model together and choose a model that supports function calling. `.env` is ignored by Git. Shell environment variables take precedence over matching `.env` values. Restart the worker after changing them.

Cloud drafting sends the task prompt and the assigned customer's number, balance, credit limit, and blocked status to the configured provider. Use demonstration customers for cloud testing.

## 6. Start the worker and open the portal

From `worker/`, run one worker process and keep the terminal open.

```powershell
.\.venv\Scripts\uvicorn.exe agent:app --host 127.0.0.1 --port 8000
```

To have Python read `AGENT_HOST` and `AGENT_PORT` from `.env`, run `.\.venv\Scripts\python.exe agent.py` instead. Keep the address and port aligned with the AL webhook at `127.0.0.1:8000`.

In another terminal, verify the connection.

```powershell
Invoke-RestMethod -Uri 'http://127.0.0.1:8000/health' -TimeoutSec 35
```

Check that `bc_connected` and `llm_configured` are both true and that `model` shows the expected model. The `mode` is `CLOUD_HYBRID` for Groq or OpenRouter and `LOCAL` for a loopback model endpoint. `llm_configured` checks the presence of a configured key. Submitting a task tests the model connection and its response format.

Open the [reviewer portal](http://127.0.0.1:8000/) on the same computer. After changing the worker code or `.env`, stop Uvicorn with **Ctrl+C** and run the start command again.

## 7. Run an end-to-end test

1. In the portal, choose a CRONUS customer using the **Customer** lookup. The ledger shows the balance, credit limit, blocked status, and comments stored in BC.
2. Enter a task prompt or select a prompt chip, then click **Submit Request to BC**. A sample prompt is `Summarize the customer's balance and blocked status. Draft a one-line account note.`
3. Watch the task move through **Queued**, **Processing**, and **Pending Review**. The queue refreshes every 2.5 seconds. The worker terminal normally shows `201 Created` for submission and `202 Accepted` for the webhook.
4. Read the full **Agent Reasoning** and review or edit **Proposed Comment**. Click **Approve & Commit to Business Central** when the note is ready.
5. Confirm the task is **Executed** and the note appears under **Business Central comments** in the ledger. A successful approval returns `204 No Content`.

You can also use **Simple Agent Workbench** in the BC web client. Choose **New**, enter a task prompt and customer, and leave the row to save it. Use **View Task Details** to read the full proposal and **Approve & Apply to Customer** to approve it. Tasks from both interfaces appear in the same portal queue.

## How the demo works

1. **Business Central queues the task.** The portal creates a BC task through the API. The AL extension schedules a background job, marks the task **Processing**, and posts its ID, customer number, and prompt to the worker.
2. **The worker drafts a proposal.** It retrieves the assigned BC customer and supplies the live account facts to a separate LLM drafting request. The worker validates the result and sets the BC task to **Pending Review** using its current OData ETag. It reports failures in **Agent Reasoning**.
3. **A person approves the customer write.** If the reviewer edits the comment, the portal saves it using the current ETag. The BC approval action inserts the comment and marks the task **Executed** in one transaction. If the edit saves and approval fails, the edited proposal stays pending for another review.
4. **The portal reads results from Business Central.** BC stores customer figures, task records, approvals, and comments. The worker's local `.jobs.sqlite3` file keeps accepted webhook jobs available for recovery across restarts. Keep it while jobs are pending.

| Field | Limit and purpose |
| --- | --- |
| **Task Prompt** | 500 characters of free-form text for the assigned customer. The worker can use the customer's number, balance, credit limit, and blocked status. |
| **Agent Reasoning** | 1,024 characters for the reviewer to read before approval. |
| **Proposed Comment** | 80 characters for one standard BC customer `Comment Line`. The worker trims longer drafts to fit, and the portal allows editing within the same limit. [Microsoft Comment Line reference](https://learn.microsoft.com/en-us/dynamics365/business-central/application/base-application/table/microsoft.foundation.comment.comment-line) |

A vague prompt can produce a general answer or skip a detail you expected. Name the facts or calculation you want in the note. For example, ask for a utilization percentage when a credit limit is set and ask the agent to say `No credit limit set` when the limit is zero.

### Where the pieces live

| File | Role |
| --- | --- |
| [`AgentTablesAndAPIs.al`](../AgentTablesAndAPIs.al) | Task table and status enum, task/customer/comment APIs, BC approval transaction, and permission sets. |
| [`AgentEventsAndWorkbench.al`](../AgentEventsAndWorkbench.al) | Task scheduler and webhook codeunits, **Simple Agent Workbench** (page `50102`), and **Simple Agent Task Details** (page `50104`). |
| [`worker/agent.py`](agent.py) | FastAPI routes, Windows-authenticated BC requests, webhook processing, and LLM drafting. |
| [`portal/index.html`](../portal/index.html) | Local reviewer portal served by the worker. |

## Switch to a local model

Start the local model server, update the `LLM_*` values in `.env`, then restart the worker. For Ollama, run `ollama pull llama3.1` to download the model. If the Ollama server is stopped, start it with `ollama serve`. [Ollama tool support](https://ollama.com/blog/tool-support)

```dotenv
LLM_BASE_URL=http://127.0.0.1:11434/v1
LLM_API_KEY=ollama
LLM_MODEL=llama3.1
```

For local vLLM, serve the model on port `8001` with automatic tool choice and a tool parser appropriate to the served model. Use the server's configured key, or use `local` for an unauthenticated local server. [vLLM tool calling](https://docs.vllm.ai/en/stable/features/tool_calling/)

```dotenv
LLM_BASE_URL=http://127.0.0.1:8001/v1
LLM_API_KEY=local
LLM_MODEL=your-served-model-id
```

`/health` should now report `LOCAL`. BC still sends its webhook to the Python worker on port `8000`.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `AL1022` for Microsoft `Application` or `System` | Check **Local BC280** and developer port `7049`, then run **AL: Download Symbols** again. The symbols must match BC28. |
| `AL1001` for `app.json` | Open the project root in VS Code and confirm `app.json` is present there. |
| `AL1028` for a locked `.app` | Let the other build or publish finish and close any program holding the package open. For an already built package, run **AL: Publish extension without building** from the Command Palette. |
| `/health` shows `bc_connected: false` | Read `bc_error`. Check BC280 and SQL Server, API port `7048`, `BC_COMPANY_NAME`, the installed extension, and the Windows account's permissions. |
| A task fails before the worker receives its webhook | Check that Uvicorn is listening on `127.0.0.1:8000`, the BC task scheduler is enabled, and both the extension's HttpClient permission and server loopback allowlist are configured. |
| A task shows **Failed** | Read **Agent Reasoning** and check the worker terminal. For a drafting failure, check the model ID, provider API key, and provider error. Submit a fresh task after correcting the cause. |
| Submission returns `504 Gateway Timeout` | Refresh the queue before retrying. BC may have saved the task even if the portal timed out waiting for the response. If BC reads or publishing also stall, check the BC and SQL Server event logs. SQL error `701` can indicate memory pressure. |
| The review shows a stale proposal or an approval conflict | Load the latest proposal from BC, review it again, and approve the current version. |
