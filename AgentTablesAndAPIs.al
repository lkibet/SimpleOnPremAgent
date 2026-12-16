// Business Central stores the task, exposes it through APIs, and applies approved comments.
namespace LocalDev.SimpleOnPremAgent;

using Microsoft.Foundation.Comment;
using Microsoft.Sales.Customer;
using Microsoft.Sales.Receivables;

// These states track the task from submission through processing and human review.
enum 50100 "Simple Agent Status"
{
    Extensible = false;

    value(0; Queued) { Caption = 'Queued'; }
    value(1; Processing) { Caption = 'Processing'; }
    value(2; PendingReview) { Caption = 'Pending Review'; }
    value(3; Executed) { Caption = 'Executed'; }
    value(4; Failed) { Caption = 'Failed'; }
}

// Store the original request, the model's draft, and the current status in Business Central.
table 50100 "Simple Agent Task"
{
    Caption = 'Simple Agent Task';
    DataClassification = CustomerContent;

    fields
    {
        // This sequence number makes tasks easy to identify and order in the Workbench.
        field(1; "Entry No."; BigInteger)
        {
            Caption = 'Entry No.';
            AutoIncrement = true;
        }

        // A task belongs to one customer and starts in the queue.
        field(2; "Task Prompt"; Text[500])
        {
            Caption = 'Task Prompt';
        }
        field(3; "Customer No."; Code[20])
        {
            Caption = 'Customer No.';
            TableRelation = Customer."No.";
        }
        field(4; Status; Enum "Simple Agent Status")
        {
            Caption = 'Status';
            InitValue = Queued;
        }

        // Keep the review explanation separate from the short customer comment.
        field(5; "Agent Reasoning"; Text[1024])
        {
            Caption = 'Agent Reasoning';
        }
        // Match the 80-character limit of a standard customer comment line.
        field(6; "Proposed Comment"; Text[80])
        {
            Caption = 'Proposed Comment';
        }
    }

    keys
    {
        key(PK; "Entry No.")
        {
            Clustered = true;
        }
    }

    // Require a complete request before the task can be saved and scheduled.
    trigger OnInsert()
    begin
        Rec.TestField("Task Prompt");
        Rec.TestField("Customer No.");
        Rec.TestField(Status, Rec.Status::Queued);
    end;

    // This is the shared approval path for the portal and the BC Workbench.
    procedure ApplyApprovedProposal()
    var
        Customer: Record Customer;
        CommentLine: Record "Comment Line";
        NextLineNo: Integer;
        ApprovedComment: Text[80];
    begin
        // Reload under a lock so an old or repeated approval cannot apply a changed proposal.
        ApprovedComment := Rec."Proposed Comment";
        Rec.LockTable();
        Rec.Get(Rec."Entry No.");
        Rec.TestField(Status, Rec.Status::PendingReview);
        Rec.TestField("Proposed Comment");
        Rec.TestField("Proposed Comment", ApprovedComment);
        Customer.Get(Rec."Customer No.");

        // Find the next line number for this customer while holding the comment-table lock.
        CommentLine.LockTable();
        CommentLine.SetRange("Table Name", CommentLine."Table Name"::Customer);
        CommentLine.SetRange("No.", Customer."No.");
        NextLineNo := 10000;
        if CommentLine.FindLast() then
            NextLineNo := CommentLine."Line No." + 10000;

        // Use the standard BC comment setup before saving the approved text.
        CommentLine.Init();
        CommentLine."Table Name" := CommentLine."Table Name"::Customer;
        CommentLine."No." := Customer."No.";
        CommentLine."Line No." := NextLineNo;
        CommentLine.SetUpNewLine();
        CommentLine.Comment := Rec."Proposed Comment";
        CommentLine.Insert(true);

        // Both records are saved in the same transaction.
        Rec.Status := Rec.Status::Executed;
        Rec.Modify(true);
    end;
}

// The portal and worker use this API to create, read, and update tasks.
page 50100 "Simple Agent Task API"
{
    Caption = 'Simple Agent Task API';
    PageType = API;
    APIPublisher = 'localdev';
    APIGroup = 'agent';
    APIVersion = 'v1.0';
    EntityName = 'agentTask';
    EntitySetName = 'agentTasks';
    SourceTable = "Simple Agent Task";
    // API URLs identify a task by the same GUID that BC sends in the webhook.
    ODataKeyFields = SystemId;
    DelayedInsert = true;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            // These names are the JSON fields used by the Python worker and portal.
            repeater(Tasks)
            {
                field(id; Rec.SystemId) { Caption = 'Id'; Editable = false; }
                field(entryNo; Rec."Entry No.") { Caption = 'Entry No.'; Editable = false; }
                field(taskPrompt; Rec."Task Prompt") { Caption = 'Task Prompt'; }
                field(customerNo; Rec."Customer No.") { Caption = 'Customer No.'; }
                field(status; Rec.Status) { Caption = 'Status'; }
                field(agentReasoning; Rec."Agent Reasoning") { Caption = 'Agent Reasoning'; }
                field(proposedComment; Rec."Proposed Comment") { Caption = 'Proposed Comment'; }
            }
        }
    }

    // A submission provides the request. The worker adds its proposal later.
    trigger OnInsertRecord(BelowxRec: Boolean): Boolean
    begin
        if (Rec."Agent Reasoning" <> '') or (Rec."Proposed Comment" <> '') then
            Error(NewTaskProposalErr);
        exit(true);
    end;

    // Validate updates against the task's current saved state.
    trigger OnModifyRecord(): Boolean
    var
        CurrentTask: Record "Simple Agent Task";
    begin
        CurrentTask.LockTable();
        CurrentTask.Get(Rec."Entry No.");
        CurrentTask.TestField("Task Prompt", Rec."Task Prompt");
        CurrentTask.TestField("Customer No.", Rec."Customer No.");

        // During review, allow edits to the proposed comment and preserve the original reasoning.
        if CurrentTask.Status = CurrentTask.Status::PendingReview then begin
            Rec.TestField(Status, Rec.Status::PendingReview);
            Rec.TestField("Agent Reasoning", CurrentTask."Agent Reasoning");
            Rec.TestField("Proposed Comment");
            exit(true);
        end;

        // A processing task can receive a draft for review or an error from the worker.
        CurrentTask.TestField(Status, CurrentTask.Status::Processing);
        case Rec.Status of
            Rec.Status::PendingReview:
                Rec.TestField("Proposed Comment");
            Rec.Status::Failed:
                Rec.TestField("Agent Reasoning");
            else
                Error(InvalidTaskUpdateErr);
        end;
        exit(true);
    end;

    // This API action applies an approval and identifies the updated task in the response.
    [ServiceEnabled]
    procedure ApproveAndApply(var ActionContext: WebServiceActionContext)
    begin
        Rec.ApplyApprovedProposal();
        ActionContext.SetObjectType(ObjectType::Page);
        ActionContext.SetObjectId(Page::"Simple Agent Task API");
        ActionContext.AddEntityKey(Rec.FieldNo(SystemId), Rec.SystemId);
        ActionContext.SetResultCode(WebServiceActionResultCode::Updated);
    end;

    var
        NewTaskProposalErr: Label 'Submit proposals after the task starts processing.';
        InvalidTaskUpdateErr: Label 'A processing task can be marked Pending Review or Failed.';
}

// Expose basic customer details and account figures as a read-only endpoint.
page 50101 "Simple Customer API"
{
    Caption = 'Simple Customer API';
    PageType = API;
    APIPublisher = 'localdev';
    APIGroup = 'agent';
    APIVersion = 'v1.0';
    EntityName = 'customer';
    EntitySetName = 'customers';
    SourceTable = Customer;
    ODataKeyFields = SystemId;
    Editable = false;
    InsertAllowed = false;
    ModifyAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            repeater(Customers)
            {
                field(id; Rec.SystemId) { Caption = 'Id'; }
                field(no; Rec."No.") { Caption = 'No.'; }
                field(name; Rec.Name) { Caption = 'Name'; }
                field(balanceLcy; Rec."Balance (LCY)") { Caption = 'Balance (LCY)'; }
                field(creditLimitLcy; Rec."Credit Limit (LCY)") { Caption = 'Credit Limit (LCY)'; }
                field(blocked; Rec.Blocked) { Caption = 'Blocked'; }
            }
        }
    }
}

// Read approved comments directly from the standard Business Central comment table.
page 50103 "Simple Customer Comment API"
{
    Caption = 'Simple Customer Comment API';
    PageType = API;
    APIPublisher = 'localdev';
    APIGroup = 'agent';
    APIVersion = 'v1.0';
    EntityName = 'customerComment';
    EntitySetName = 'customerComments';
    SourceTable = "Comment Line";
    // The shared table also holds comments for other record types.
    SourceTableView = where("Table Name" = const(Customer));
    ODataKeyFields = SystemId;
    Editable = false;
    InsertAllowed = false;
    ModifyAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            repeater(CustomerComments)
            {
                field(id; Rec.SystemId) { Caption = 'Id'; }
                field(customerNo; Rec."No.") { Caption = 'Customer No.'; }
                field(lineNo; Rec."Line No.") { Caption = 'Line No.'; }
                field(commentDate; Rec.Date) { Caption = 'Comment Date'; }
                field(comment; Rec.Comment) { Caption = 'Comment'; }
            }
        }
    }
}

// The worker reads customer data and writes proposals back to task records.
permissionset 50100 "Simple Agent Worker"
{
    Caption = 'Simple Agent Worker';
    Assignable = true;
    Permissions = tabledata "Simple Agent Task" = RM,
                  tabledata Customer = R,
                  tabledata "Cust. Ledger Entry" = R,
                  tabledata "Detailed Cust. Ledg. Entry" = R,
                  table "Simple Agent Task" = X,
                  page "Simple Agent Task API" = X,
                  page "Simple Customer API" = X;
}

// Reviewers can submit tasks, open the workbench, and insert approved comments.
permissionset 50101 "Simple Agent Review"
{
    Caption = 'Simple Agent Reviewer';
    Assignable = true;
    Permissions = tabledata "Simple Agent Task" = RIM,
                  tabledata Customer = R,
                  tabledata "Comment Line" = RI,
                  table "Simple Agent Task" = X,
                  page "Simple Agent Task API" = X,
                  page "Simple Customer Comment API" = X,
                  page "Simple Agent Workbench" = X,
                  page "Simple Agent Task Details" = X,
                  codeunit "Simple Agent Events" = X,
                  codeunit "Simple Agent Webhook" = X,
                  codeunit "Simple Agent Error" = X;
}
