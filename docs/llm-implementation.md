1. First, recognise that Butler has two different AI integration requirements
There are two systems that are easy to conflate.
Engineering intelligence
Development-time agent network

Claude Code, specialist engineering agents, skills, hooks, LangSmith-style tracing and engineering memory.

Its purpose is to help build, test and improve Butler.


Product intelligence
Butler's runtime intelligence

The LLM interface that Butler itself uses when interacting with its users.

Its purpose is to understand intentions, retrieve context, plan workflows, reason over information and produce outcomes.


These systems may share concepts, evaluation practices and some schemas, but they must not share unrestricted credentials, memory or execution permissions.

The integration we're discussing is primarily the second one.

I would make this a distinct product capability in butlerv1.
2. The architecture I recommend
Do not put the LLM interface directly inside the Chrome extension, and don't let individual agents call provider APIs independently.

Instead:
- macOS owns the primary product runtime and user-facing authority.
- Chrome remains a context capture and relay component.
- The Intelligence Runtime coordinates model interactions.
- Memory and workflow services provide structured context.
- A provider adapter handles actual model communication.
Proposed Butler Intelligence Runtime
Butler User Interface

Conversation · Goals · Workspace · Approvals


Intelligence API

Typed requests · Responses · Streaming · Sessions


Intelligence Runtime
Context assembler
Relevant memory

Reasoning engine
Interpretation

Tool coordinator
Controlled actions

Workflow planner
Goal execution




Model Gateway

Provider selection · Model adapters · Streaming · Retries


OpenAI
Adapter

Anthropic
Adapter

Local models
Adapter


The runtime also connects to Butler's governed memory, workflow, artifact and permission services. They are not owned by the model provider.

The model should never be the source of truth for whether an action has happened, a task is complete, a memory is approved or a permission exists.

Those are application-level responsibilities.
3. Where should the runtime live?
There are two credible implementation options.
Consideration	Swift-native runtime	Python intelligence service
Integration with macOS	Excellent	Requires bridge
Model SDK ecosystem	More limited	Excellent
LangGraph integration	Less natural	Excellent
Pydantic and schema validation	Codable	Excellent
Evaluation and experimentation	Good	Excellent
Native permissions and Keychain	Excellent	Requires host integration
Agent orchestration complexity	Becomes harder	Better suited
Packaging	Simpler	More involved

Given the direction we're taking Butler, I favour a Python Intelligence Runtime managed by the Swift macOS application, with one important qualification: Swift must remain the authority over the operating system and user permissions.

This gives you the best separation of responsibilities.
Recommended technology allocation
Swift: Butler Host

The trusted native application
- User interface and streaming presentation.
- macOS integrations.
- Keychain and credentials.
- User identity and permissions.
- Native action execution.
- Sidecar process supervision.


Python: Intelligence Runtime

The reasoning and orchestration layer
- LLM provider adapters.
- Conversation interpretation.
- Context assembly.
- Memory retrieval.
- Agent orchestration.
- Goal planning.
- Workflow reasoning.
- Evaluation and tracing.


TypeScript: Chrome Extension

The browser integration layer
- Capture permitted browser context.
- Communicate with native host.
- Display browser-specific interfaces.
- Never directly execute unrestricted model tools.


How should Swift and Python communicate?
I would initially use a managed subprocess with a JSON-RPC-style protocol over standard input and output.

The Swift application launches the Python runtime and supervises its lifecycle.
#chatgpt-mermaid-_r_13q_{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;fill:rgb(237, 237, 237);}@keyframes edge-animation-frame{from{stroke-dashoffset:0;}}@keyframes dash{to{stroke-dashoffset:0;}}#chatgpt-mermaid-_r_13q_ .edge-animation-slow{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 50s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_13q_ .edge-animation-fast{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 20s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_13q_ .error-icon{fill:rgb(48, 48, 48);}#chatgpt-mermaid-_r_13q_ .error-text{fill:rgb(237, 237, 237);stroke:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .edge-thickness-normal{stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .edge-thickness-thick{stroke-width:3.5px;}#chatgpt-mermaid-_r_13q_ .edge-pattern-solid{stroke-dasharray:0;}#chatgpt-mermaid-_r_13q_ .edge-thickness-invisible{stroke-width:0;fill:none;}#chatgpt-mermaid-_r_13q_ .edge-pattern-dashed{stroke-dasharray:3;}#chatgpt-mermaid-_r_13q_ .edge-pattern-dotted{stroke-dasharray:2;}#chatgpt-mermaid-_r_13q_ .marker{fill:rgb(175, 175, 175);stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_13q_ .marker.cross{stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_13q_ svg{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;}#chatgpt-mermaid-_r_13q_ p{margin:0;}#chatgpt-mermaid-_r_13q_ .label{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .cluster-label text{fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .cluster-label span{color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .cluster-label span p{background-color:transparent;}#chatgpt-mermaid-_r_13q_ .label text,#chatgpt-mermaid-_r_13q_ span{fill:rgb(237, 237, 237);color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .node rect,#chatgpt-mermaid-_r_13q_ .node circle,#chatgpt-mermaid-_r_13q_ .node ellipse,#chatgpt-mermaid-_r_13q_ .node polygon,#chatgpt-mermaid-_r_13q_ .node path{fill:rgb(9, 23, 44);stroke:rgb(31, 78, 148);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .rough-node .label text,#chatgpt-mermaid-_r_13q_ .node .label text,#chatgpt-mermaid-_r_13q_ .image-shape .label,#chatgpt-mermaid-_r_13q_ .icon-shape .label{text-anchor:middle;}#chatgpt-mermaid-_r_13q_ .node .katex path{fill:#000;stroke:#000;stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .rough-node .label,#chatgpt-mermaid-_r_13q_ .node .label,#chatgpt-mermaid-_r_13q_ .image-shape .label,#chatgpt-mermaid-_r_13q_ .icon-shape .label{text-align:center;}#chatgpt-mermaid-_r_13q_ .node.clickable{cursor:pointer;}#chatgpt-mermaid-_r_13q_ .root .anchor path{fill:rgb(175, 175, 175)!important;stroke-width:0;stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_13q_ .arrowheadPath{fill:rgb(175, 175, 175);}#chatgpt-mermaid-_r_13q_ .edgePath .path{stroke:rgb(175, 175, 175);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .flowchart-link{stroke:rgb(175, 175, 175);fill:none;}#chatgpt-mermaid-_r_13q_ .edgeLabel{background-color:rgb(0, 0, 0);text-align:center;}#chatgpt-mermaid-_r_13q_ .edgeLabel p{background-color:rgb(0, 0, 0);}#chatgpt-mermaid-_r_13q_ .edgeLabel rect{opacity:0.5;background-color:rgb(0, 0, 0);fill:rgb(0, 0, 0);}#chatgpt-mermaid-_r_13q_ .labelBkg{background-color:rgba(0, 0, 0, 0.5);}#chatgpt-mermaid-_r_13q_ .cluster rect{fill:rgb(48, 48, 48);stroke:rgba(255, 255, 255, 0.15);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .cluster text{fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ .cluster span{color:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ div.mermaidTooltip{position:absolute;text-align:center;max-width:200px;padding:2px;font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:12px;background:rgb(48, 48, 48);border:1px solid rgba(255, 255, 255, 0.15);border-radius:2px;pointer-events:none;z-index:100;}#chatgpt-mermaid-_r_13q_ .flowchartTitleText{text-anchor:middle;font-size:18px;fill:rgb(237, 237, 237);}#chatgpt-mermaid-_r_13q_ rect.text{fill:none;stroke-width:0;}#chatgpt-mermaid-_r_13q_ .icon-shape,#chatgpt-mermaid-_r_13q_ .image-shape{background-color:rgb(0, 0, 0);text-align:center;}#chatgpt-mermaid-_r_13q_ .icon-shape p,#chatgpt-mermaid-_r_13q_ .image-shape p{background-color:rgb(0, 0, 0);padding:2px;}#chatgpt-mermaid-_r_13q_ .icon-shape .label rect,#chatgpt-mermaid-_r_13q_ .image-shape .label rect{opacity:0.5;background-color:rgb(0, 0, 0);fill:rgb(0, 0, 0);}#chatgpt-mermaid-_r_13q_ .label-icon{display:inline-block;height:1em;overflow:visible;vertical-align:-0.125em;}#chatgpt-mermaid-_r_13q_ .node .label-icon path{fill:currentColor;stroke:revert;stroke-width:revert;}#chatgpt-mermaid-_r_13q_ .node .neo-node{stroke:rgb(31, 78, 148);}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node rect,#chatgpt-mermaid-_r_13q_ [data-look="neo"].cluster rect,#chatgpt-mermaid-_r_13q_ [data-look="neo"].node polygon{stroke:url(#chatgpt-mermaid-_r_13q_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_13q_ [data-look="neo"].swimlane.cluster rect{filter:none;}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node path{stroke:url(#chatgpt-mermaid-_r_13q_-gradient);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node .outer-path{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node .neo-line path{stroke:rgb(31, 78, 148);filter:none;}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node circle{stroke:url(#chatgpt-mermaid-_r_13q_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_13q_ [data-look="neo"].node circle .state-start{fill:#000000;}#chatgpt-mermaid-_r_13q_ [data-look="neo"].icon-shape .icon{fill:url(#chatgpt-mermaid-_r_13q_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_13q_ [data-look="neo"].icon-shape .icon-neo path{stroke:url(#chatgpt-mermaid-_r_13q_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_13q_ .node text{font-size:14px;font-weight:600;letter-spacing:normal;fill:rgb(153, 206, 255);}#chatgpt-mermaid-_r_13q_ .edgeLabels text{font-size:13px;font-weight:600;letter-spacing:-0.08px;fill:rgb(153, 206, 255);}#chatgpt-mermaid-_r_13q_ .node tspan[font-weight="normal"],#chatgpt-mermaid-_r_13q_ .edgeLabels tspan[font-weight="normal"]{font-weight:600;}#chatgpt-mermaid-_r_13q_ .edgeLabel .label rect{opacity:1;rx:13px;ry:13px;fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .node rect,#chatgpt-mermaid-_r_13q_ .node circle,#chatgpt-mermaid-_r_13q_ .node ellipse,#chatgpt-mermaid-_r_13q_ .node polygon,#chatgpt-mermaid-_r_13q_ .node path{fill:rgb(0, 40, 77);stroke:rgba(255, 255, 255, 0.1);stroke-width:1px;}#chatgpt-mermaid-_r_13q_ .node rect{rx:16px;ry:16px;}#chatgpt-mermaid-_r_13q_ .mermaid-decision .label-container{fill:rgb(0, 14, 26);stroke:rgb(26, 62, 95);stroke-dasharray:2,2;}#chatgpt-mermaid-_r_13q_ .edgePaths .flowchart-link{stroke:rgb(175, 175, 175);stroke-width:1px;stroke-linecap:round;stroke-linejoin:round;}#chatgpt-mermaid-_r_13q_ .marker{fill:rgb(175, 175, 175);stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_13q_ :root{--mermaid-font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";}Butler macOS AppSidecar SupervisorPython Intelligence RuntimeModel GatewayLLM ProviderButler Native ServicesStart and superviseJSON-RPC over stdioAuthorised action requestAction resultResult event





Why this approach?
- No generic localhost HTTP server needs to be exposed.
- Chrome cannot bypass the native host and access the intelligence runtime.
- Swift controls process startup, shutdown and recovery.
- The protocol can support streaming events.
- The runtime can eventually be replaced with a remote service without changing the user-facing interface.
Use a versioned message envelope, request IDs, cancellation, timeouts and explicit error types. Keep standard output exclusively for protocol messages and send diagnostics to standard error.

For production, harden the subprocess with restricted filesystem access, resource limits, signed application components and a carefully defined credential boundary.
4. Design the LLM interface before selecting the model
This is the part I would be particularly careful about.

You don't want to build an interface that only supports sending text and receiving text. That would be insufficient for the intelligence engine we've discussed.

You need an interface that supports at least six interaction patterns.
Capability	Butler requirement
Generate	Produce conversational and analytical responses
Stream	Deliver responses progressively to the UI
Structure	Return validated domain objects
Reason	Interpret context and propose plans
Use tools	Request controlled application capabilities
Continue	Resume interactions and multi-step operations

I'd define a common provider contract.
4.1 Provider interface
Conceptually:
from typing import Protocol, AsyncIteratorclass ModelProvider(Protocol):    async def generate(        self,        request: ModelRequest,    ) -> ModelResponse:        ...    async def stream(        self,        request: ModelRequest,    ) -> AsyncIterator[ModelEvent]:        ...    async def get_capabilities(        self,    ) -> ModelCapabilities:        ...



Supporting domain objects:
class ModelRequest:    request_id: str    model_profile: str    messages: list    instructions: str | None    response_schema: dict | None    available_tools: list    metadata: dictclass ModelResponse:    request_id: str    content: str | None    structured_output: dict | None    tool_calls: list    finish_reason: str    usage: dict    provider_metadata: dictclass ModelCapabilities:    streaming: bool    structured_output: bool    tool_calling: bool    vision: bool    reasoning: bool    context_window: int | None



These are illustrative Python interfaces. I'd implement the actual models using Pydantic v2 and explicit discriminated unions for content and event types.

One critical design detail: don't make the common interface pretend every provider has identical capabilities.

A provider may support a particular tool format, structured output mode or context limit differently. Preserve those differences inside the adapter and capability registry.
4.2 Provider adapters
Start with two cloud adapters, but only activate one initially.










OpenAI adapter

Responses API

Structured outputs, function calling and typed streaming events. 
OpenAI API Reference+2


OpenAI tools documentation













Anthropic adapter

Messages API

Tool use, structured outputs and streaming. 
Claude API Reference+2


Anthropic structured outputs documentation













Local model adapter

Future privacy and offline option

Support a local inference runtime such as Ollama when the use case warrants it.



The current OpenAI Responses API supports stateful interactions, tools and structured outputs. Anthropic's Messages API supports tool use and structured output, but its conversation history is ordinarily supplied by the caller. This is precisely why Butler should own its canonical conversation and memory state rather than depend on provider-specific conversation storage. 
OpenAI API Reference+2


My recommendation: start with whichever provider gives you the best combination of reasoning quality, tool reliability, cost and data-handling terms for your initial use case. Don't build two complete integrations before proving one.
5. The most important architectural distinction: LLM versus Intelligence Runtime
I would create separate services for the following responsibilities.
Component	Responsibility	Should it use an LLM?
Conversation service	Maintain interaction state	Sometimes
Context assembler	Retrieve relevant information	Not necessarily
Intent interpreter	Understand user requests	Yes
Goal planner	Propose workflow structure	Yes
Workflow engine	Manage task state and dependencies	No
Memory service	Store and retrieve knowledge	Sometimes
Reflection service	Identify useful lessons	Yes
Approval service	Enforce human decisions	No
Tool coordinator	Validate and execute actions	Sometimes
Evaluation service	Assess performance	Sometimes

This is a very important design boundary.

For example, a user asks:

"Help me create a business plan."

The LLM interprets the request and proposes a goal blueprint.

Butler validates that proposal against its schema.

The user approves the goal.

The workflow engine creates the actual tasks and manages their state.

The LLM can then help execute each task.

The LLM does not decide that the workflow has been approved or completed.
5.1 Tool execution should be controlled by Butler
I would introduce a capability registry.

For example:
capabilities:

  memory.search:
    risk: low
    approval: not_required

  goals.create:
    risk: medium
    approval: user_confirmation

  documents.create:
    risk: medium
    approval: configurable

  browser.navigate:
    risk: medium
    approval: policy_controlled

  email.send:
    risk: high
    approval: explicit

  memory.promote:
    risk: high
    approval: human_only


The model can request a capability, but it cannot grant itself access to that capability.

The execution sequence should be:
1. Model proposes a tool call.
2. Runtime validates its schema.
3. Policy engine checks the permission.
4. Butler requests user approval if necessary.
5. Native host executes the operation.
6. Result is returned to the runtime.
7. Butler records the outcome.
This keeps the model outside the security authority boundary.

6. The initial conversation pipeline
I would make the first working feature a persistent conversational assistant with context retrieval.

Not a sophisticated multi-agent system yet.
Model ProviderMemory ServicesIntelligence RuntimeNative HostButler UIModel ProviderMemory ServicesIntelligence RuntimeNative HostButler UI#chatgpt-mermaid-_r_15a_{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;fill:rgb(237, 237, 237);}@keyframes edge-animation-frame{from{stroke-dashoffset:0;}}@keyframes dash{to{stroke-dashoffset:0;}}#chatgpt-mermaid-_r_15a_ .edge-animation-slow{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 50s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_15a_ .edge-animation-fast{stroke-dasharray:9,5!important;stroke-dashoffset:900;animation:dash 20s linear infinite;stroke-linecap:round;}#chatgpt-mermaid-_r_15a_ .error-icon{fill:rgb(48, 48, 48);}#chatgpt-mermaid-_r_15a_ .error-text{fill:rgb(237, 237, 237);stroke:rgb(237, 237, 237);}#chatgpt-mermaid-_r_15a_ .edge-thickness-normal{stroke-width:1px;}#chatgpt-mermaid-_r_15a_ .edge-thickness-thick{stroke-width:3.5px;}#chatgpt-mermaid-_r_15a_ .edge-pattern-solid{stroke-dasharray:0;}#chatgpt-mermaid-_r_15a_ .edge-thickness-invisible{stroke-width:0;fill:none;}#chatgpt-mermaid-_r_15a_ .edge-pattern-dashed{stroke-dasharray:3;}#chatgpt-mermaid-_r_15a_ .edge-pattern-dotted{stroke-dasharray:2;}#chatgpt-mermaid-_r_15a_ .marker{fill:rgb(175, 175, 175);stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_15a_ .marker.cross{stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_15a_ svg{font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";font-size:16px;}#chatgpt-mermaid-_r_15a_ p{margin:0;}#chatgpt-mermaid-_r_15a_ .actor{stroke:rgb(31, 78, 148);fill:rgb(9, 23, 44);stroke-width:1;}#chatgpt-mermaid-_r_15a_ rect.actor.outer-path[data-look="neo"]{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ rect.note[data-look="neo"]{stroke:rgb(58, 132, 63);fill:rgb(48, 48, 48);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ text.actor>tspan{fill:rgb(237, 237, 237);stroke:none;}#chatgpt-mermaid-_r_15a_ .actor-line{stroke:rgb(175, 175, 175);}#chatgpt-mermaid-_r_15a_ .innerArc{stroke-width:1.5;stroke-dasharray:none;}#chatgpt-mermaid-_r_15a_ .messageLine0{stroke-width:1.5;stroke-dasharray:none;stroke:rgb(154, 154, 154);}#chatgpt-mermaid-_r_15a_ .messageLine1{stroke-width:1.5;stroke-dasharray:2,2;stroke:rgb(154, 154, 154);}#chatgpt-mermaid-_r_15a_ [id$="-arrowhead"] path{fill:rgb(154, 154, 154);stroke:rgb(154, 154, 154);}#chatgpt-mermaid-_r_15a_ .sequenceNumber{fill:rgb(0, 0, 0);}#chatgpt-mermaid-_r_15a_ [id$="-sequencenumber"]{fill:rgb(154, 154, 154);}#chatgpt-mermaid-_r_15a_ [id$="-crosshead"] path{fill:rgb(154, 154, 154);stroke:rgb(154, 154, 154);}#chatgpt-mermaid-_r_15a_ .messageText{fill:rgb(237, 237, 237);stroke:none;}#chatgpt-mermaid-_r_15a_ .labelBox{stroke:rgba(255, 255, 255, 0.15);fill:rgb(0, 0, 0);filter:none;}#chatgpt-mermaid-_r_15a_ .labelText,#chatgpt-mermaid-_r_15a_ .labelText>tspan{fill:rgb(237, 237, 237);stroke:none;}#chatgpt-mermaid-_r_15a_ .loopText,#chatgpt-mermaid-_r_15a_ .loopText>tspan{fill:rgb(237, 237, 237);stroke:none;}#chatgpt-mermaid-_r_15a_ .sectionTitle,#chatgpt-mermaid-_r_15a_ .sectionTitle>tspan{fill:rgb(237, 237, 237);stroke:none;}#chatgpt-mermaid-_r_15a_ .loopLine{stroke-width:2px;stroke-dasharray:2,2;stroke:rgba(255, 255, 255, 0.15);fill:rgba(255, 255, 255, 0.15);}#chatgpt-mermaid-_r_15a_ .note{stroke:rgb(58, 132, 63);fill:rgb(48, 48, 48);}#chatgpt-mermaid-_r_15a_ .noteText,#chatgpt-mermaid-_r_15a_ .noteText>tspan{fill:rgb(237, 237, 237);stroke:none;font-weight:normal;}#chatgpt-mermaid-_r_15a_ .activation0{fill:rgb(48, 48, 48);stroke:hsl(0, 0%, 8.8235294118%);}#chatgpt-mermaid-_r_15a_ .activation1{fill:rgb(48, 48, 48);stroke:hsl(0, 0%, 8.8235294118%);}#chatgpt-mermaid-_r_15a_ .activation2{fill:rgb(48, 48, 48);stroke:hsl(0, 0%, 8.8235294118%);}#chatgpt-mermaid-_r_15a_ .actorPopupMenu{position:absolute;}#chatgpt-mermaid-_r_15a_ .actorPopupMenuPanel{position:absolute;fill:rgb(9, 23, 44);box-shadow:0px 8px 16px 0px rgba(0,0,0,0.2);filter:drop-shadow(3px 5px 2px rgb(0 0 0 / 0.4));}#chatgpt-mermaid-_r_15a_ .actor-man circle,#chatgpt-mermaid-_r_15a_ line{fill:rgb(9, 23, 44);stroke-width:2px;}#chatgpt-mermaid-_r_15a_ g rect.rect{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));stroke:rgb(31, 78, 148);}#chatgpt-mermaid-_r_15a_ .node .neo-node{stroke:rgb(31, 78, 148);}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node rect,#chatgpt-mermaid-_r_15a_ [data-look="neo"].cluster rect,#chatgpt-mermaid-_r_15a_ [data-look="neo"].node polygon{stroke:url(#chatgpt-mermaid-_r_15a_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ [data-look="neo"].swimlane.cluster rect{filter:none;}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node path{stroke:url(#chatgpt-mermaid-_r_15a_-gradient);stroke-width:1px;}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node .outer-path{filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node .neo-line path{stroke:rgb(31, 78, 148);filter:none;}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node circle{stroke:url(#chatgpt-mermaid-_r_15a_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ [data-look="neo"].node circle .state-start{fill:#000000;}#chatgpt-mermaid-_r_15a_ [data-look="neo"].icon-shape .icon{fill:url(#chatgpt-mermaid-_r_15a_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ [data-look="neo"].icon-shape .icon-neo path{stroke:url(#chatgpt-mermaid-_r_15a_-gradient);filter:drop-shadow( 1px 2px 2px rgba(185,185,185,1));}#chatgpt-mermaid-_r_15a_ :root{--mermaid-font-family:-apple-system-body,ui-sans-serif,-apple-system,system-ui,"Segoe UI",Helvetica,"Apple Color Emoji",Arial,sans-serif,"Segoe UI Emoji","Segoe UI Symbol";}UserAsk a questionSubmit messageIntelligenceRequestRetrieve relevant contextContext packageStructured model requestStream responseResponse eventsRender responsePersist interaction metadataCompleted answerUser





The first version should support:
- Conversation continuity.
- Streaming responses.
- Context retrieval.
- Source references.
- Cancellation.
- Error recovery.
- Token and cost tracking.
- Explicit user-controlled persistence.
Once this works reliably, introduce structured intent interpretation and tool use.
7. Repository structure I would introduce
I'd add a distinct intelligence runtime package without mixing it into the existing engineering intelligence foundation.

Something like:
butlerv1/
│
├── core/
│   ├── macos/
│   │   └── Sources/
│   │       └── ButlerIntelligenceHost/
│   │           ├── RuntimeSupervisor.swift
│   │           ├── RuntimeConnection.swift
│   │           ├── CredentialBroker.swift
│   │           └── PermissionBroker.swift
│   │
│   ├── chrome/
│   │   └── workflow-mirror/
│   │
│   └── intelligence/
│       ├── pyproject.toml
│       │
│       ├── src/
│       │   └── butler_intelligence/
│       │       │
│       │       ├── api/
│       │       │   ├── protocol.py
│       │       │   ├── messages.py
│       │       │   └── events.py
│       │       │
│       │       ├── providers/
│       │       │   ├── base.py
│       │       │   ├── openai.py
│       │       │   ├── anthropic.py
│       │       │   └── local.py
│       │       │
│       │       ├── runtime/
│       │       │   ├── intelligence.py
│       │       │   ├── conversation.py
│       │       │   ├── model_router.py
│       │       │   └── context_builder.py
│       │       │
│       │       ├── orchestration/
│       │       │   ├── tool_coordinator.py
│       │       │   ├── agent_executor.py
│       │       │   └── workflow_runtime.py
│       │       │
│       │       ├── memory/
│       │       ├── goals/
│       │       ├── evaluation/
│       │       ├── prompts/
│       │       └── governance/
│       │
│       └── tests/
│
├── shared/
│   └── contracts/
│       ├── intelligence/
│       ├── conversation/
│       ├── tools/
│       └── workflow/
│
└── docs/
    └── intelligence-runtime/
        ├── architecture.md
        ├── provider-interface.md
        ├── runtime-protocol.md
        ├── security.md
        └── evaluation.md


This is a proposed target structure. Before creating it, reconcile it with the current repository's existing module boundaries and avoid duplicating existing contracts.

I would also keep engineering-intelligence/ separate. That package is for the development process, whereas core/intelligence/ is for Butler's product runtime.

8. LangGraph: where I would and wouldn't use it
Given your experience with LangChain and LangGraph, I think it will be tempting to make LangGraph the central runtime immediately.

I would resist that temptation, at least initially.

LangGraph is useful for workflows involving:
- Stateful multi-step reasoning.
- Conditional branching.
- Specialist agent delegation.
- Human-in-the-loop interruptions.
- Checkpointing and resumption.
- Long-running execution.
These become very relevant when Butler implements Guided Goals.

But not every operation needs a graph.

For example:
Operation	Recommended implementation
Simple conversation	Direct provider call
Context retrieval	Deterministic retrieval service
Intent classification	Structured LLM call
Goal proposal	LLM plus schema validation
Goal execution	Deterministic DAG scheduler
Complex research	LangGraph workflow
Multi-agent business planning	LangGraph workflow
Human approval	Application-level approval service
Memory promotion	Deterministic governance service

I would introduce LangGraph as an optional orchestration engine within the Python runtime.

It should not own your canonical memory database or become the authority over workflow state.

You should be able to replace the graph implementation without rewriting Butler's domain model.
9. Security and commercial deployment considerations
This needs attention before the first production integration.
API credentials
Never embed a provider API key in:
- The macOS application binary.
- The Chrome extension.
- JavaScript bundles.
- Public configuration files.
- GitHub repositories.
For an initial developer build, support user-supplied keys stored in macOS Keychain.

The Python runtime should request credentials through a narrow host-managed credential interface, not receive secrets in command-line arguments, logs or persistent configuration.

For a commercial product, I'd plan for a backend model gateway that provides:
- User authentication.
- Usage metering.
- Rate limiting.
- Provider credential management.
- Cost controls.
- Model routing.
- Abuse prevention.
This does not mean Butler must become cloud-dependent. A local inference adapter can remain available.
Privacy
The context assembler should decide exactly what information is sent to a model.

Do not send the entire memory database or complete browser history.

Instead, assemble a minimal context package containing only information relevant to the current request, with source references and sensitivity metadata.

Also ensure provider retention and data-use settings are explicitly assessed against the product's privacy requirements.
Observability
Every model request should have a trace containing:
- Request and session IDs.
- Model provider and model ID.
- Prompt version.
- Context references.
- Tool calls.
- Latency.
- Token usage.
- Cost.
- Outcome.
- Error classification.
Avoid logging raw sensitive prompts or customer content by default.

LangSmith would be useful for development tracing, but your own event and audit records should remain the source of truth.

10. Implementation plan: from zero LLM integration to a working intelligence runtime
I would break the implementation into seven phases.
Phase	Work	Exit criterion
P0	Runtime architecture and contracts	Swift/Python boundary agreed
P1	Provider interface and first adapter	Successful model calls
P2	Conversation and streaming	Working conversational interface
P3	Context and memory integration	Context-aware responses
P4	Structured outputs and tools	Validated, permission-controlled actions
P5	Goal orchestration	First end-to-end Guided Goal
P6	Evaluation and hardening	Reproducible, reliable release

Suggested first two weeks of engineering work
First implementation sprint
Illustrative sequence, assuming one primary developer
1. Days 1–2: Architecture and contracts
   - Define runtime boundary.
   - Define JSON-RPC message envelope.
   - Define ModelRequest and ModelResponse.
   - Write ADRs for runtime ownership and provider abstraction.
2. Days 3–4: Provider integration
   - Implement provider protocol.
   - Implement one adapter.
   - Test authentication, errors and retries.
   - Test structured responses.
3. Days 5–6: Native integration
   - Build Swift subprocess supervisor.
   - Implement request/response communication.
   - Implement streaming events.
   - Implement cancellation and process recovery.
4. Days 7–8: Conversation service
   - Implement session handling.
   - Persist conversation metadata.
   - Introduce prompt versioning.
   - Build initial conversation UI.
5. Days 9–10: Quality and context
   - Integrate read-only memory retrieval.
   - Add trace metadata.
   - Add schema validation.
   - Add integration tests.
   - Demonstrate context-aware conversation.
