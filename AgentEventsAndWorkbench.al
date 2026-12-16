// Business Central schedules the worker call and provides a screen for human review.
namespace LocalDev.SimpleOnPremAgent;

using Microsoft.Foundation.Comment;

// Start a background job when a real task is inserted in the queue.
codeunit 50100 "Simple Agent Events"
{
    [EventSubscriber(ObjectType::Table, Database::"Simple Agent Task", 'OnAfterInsertEvent', '', false, false)]
    local procedure ScheduleQueuedTask(var Rec: Record "Simple Agent Task"; RunTrigger: Boolean)
    begin
        if Rec.IsTemporary() or (Rec.Status <> Rec.Status::Queued) then
            exit;

        // Pass the saved task to the webhook codeunit and register its error handler.
        TaskScheduler.CreateTask(Codeunit::"Simple Agent Webhook", Codeunit::"Simple Agent Error", true,
            Rec.CurrentCompany(), CurrentDateTime(), Rec.RecordId());
    end;
}

// Mark the task as processing and hand the request to the Python worker.
codeunit 50101 "Simple Agent Webhook"
{
    TableNo = "Simple Agent Task";

    trigger OnRun()
    var
        Payload: JsonObject;
        PayloadText: Text;
        Client: HttpClient;
        Content: HttpContent;
        Headers: HttpHeaders;
        Response: HttpResponseMessage;
    begin
        Rec.LockTable();
        Rec.Get(Rec."Entry No.");
        // The scheduler can retry after Processing has been committed.
        if not (Rec.Status in [Rec.Status::Queued, Rec.Status::Processing]) then
            exit;
        if Rec.Status = Rec.Status::Queued then begin
            Rec.Status := Rec.Status::Processing;
            Rec.Modify(true);
        end;
        // Make Processing visible to the worker before it reads the record through the API.
        Commit();

        // Send the task ID, prompt, and assigned customer in the webhook payload.
        Payload.Add('taskSystemId', LowerCase(DelChr(Format(Rec.SystemId), '=', '{}')));
        Payload.Add('taskPrompt', Rec."Task Prompt");
        Payload.Add('customerNo', Rec."Customer No.");
        Payload.WriteTo(PayloadText);

        // Identify the request body as JSON for FastAPI.
        Content.WriteFrom(PayloadText);
        Content.GetHeaders(Headers);
        Headers.Remove('Content-Type');
        Headers.Add('Content-Type', 'application/json');

        // Raise an error so BC's task scheduler can run its error handler.
        if not Client.Post(WebhookUrlLbl, Content, Response) then
            Error(WebhookTransportErr, WebhookUrlLbl, GetLastErrorText());
        if not Response.IsSuccessStatusCode() then
            Error(WebhookHttpErr, Response.HttpStatusCode(), Response.ReasonPhrase());
    end;

    var
        WebhookUrlLbl: Label 'http://127.0.0.1:8000/webhook/task', Locked = true;
        WebhookTransportErr: Label 'Could not send the task to %1. %2', Comment = '%1 = webhook URL, %2 = transport error';
        WebhookHttpErr: Label 'The local webhook returned HTTP %1 (%2).', Comment = '%1 = status code, %2 = reason phrase';
}

// Report failures from the scheduled webhook in the task the reviewer sees.
codeunit 50102 "Simple Agent Error"
{
    TableNo = "Simple Agent Task";

    trigger OnRun()
    var
        ErrorText: Text;
    begin
        ErrorText := GetLastErrorText();
        Rec.LockTable();
        if not Rec.Get(Rec."Entry No.") then
            exit;
        // Preserve any result that has already moved beyond processing.
        if not (Rec.Status in [Rec.Status::Queued, Rec.Status::Processing]) then
            exit;

        Rec.Status := Rec.Status::Failed;
        Rec."Agent Reasoning" := CopyStr(ErrorText, 1, MaxStrLen(Rec."Agent Reasoning"));
        Rec.Modify(true);
    end;
}

// The Workbench provides a BC client view of the same tasks shown in the portal.
page 50102 "Simple Agent Workbench"
{
    Caption = 'Simple Agent Workbench';
    PageType = List;
    ApplicationArea = All;
    UsageCategory = Lists;
    SourceTable = "Simple Agent Task";
    // Let the user finish entering a new request before BC inserts it.
    DelayedInsert = true;
    ModifyAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            // Show the submitted request and the current worker or review result.
            repeater(Tasks)
            {
                field("Entry No."; Rec."Entry No.") { Editable = false; }
                field("Task Prompt"; Rec."Task Prompt") { }
                field("Customer No."; Rec."Customer No.") { }
                field(Status; Rec.Status) { Editable = false; }
                field("Agent Reasoning"; Rec."Agent Reasoning") { Editable = false; }
                field("Proposed Comment"; Rec."Proposed Comment") { Editable = false; }
            }
        }
    }

    actions
    {
        area(Processing)
        {
            // Open the full prompt, reasoning, and comment for the selected row.
            action(ViewTaskDetails)
            {
                Caption = 'View Task Details';
                Enabled = Rec."Entry No." <> 0;
                Image = View;
                ToolTip = 'Read the full task prompt, agent reasoning, and proposed comment.';
                RunObject = page "Simple Agent Task Details";
                RunPageLink = "Entry No." = field("Entry No.");
                RunPageView = sorting("Entry No.");
            }

            // Use the same approval transaction as the portal and refresh the selected row.
            action(ApproveAndApply)
            {
                Caption = 'Approve & Apply to Customer';
                Enabled = Rec.Status = Rec.Status::PendingReview;
                Image = Approve;
                ToolTip = 'Add the proposed comment to the customer and mark the task as executed.';
                AccessByPermission = tabledata "Comment Line" = I;

                trigger OnAction()
                begin
                    Rec.ApplyApprovedProposal();
                    CurrPage.Update(false);
                end;
            }
        }

        area(Promoted)
        {
            actionref(ViewTaskDetailsPromoted; ViewTaskDetails) { }
        }
    }
}

// This read-only card gives long text fields more room than the task list.
page 50104 "Simple Agent Task Details"
{
    Caption = 'Simple Agent Task Details';
    PageType = Card;
    ApplicationArea = All;
    SourceTable = "Simple Agent Task";
    Editable = false;
    InsertAllowed = false;
    ModifyAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            group(Task)
            {
                Caption = 'Task';
                field("Entry No."; Rec."Entry No.") { }
                field("Customer No."; Rec."Customer No.") { }
                field(Status; Rec.Status) { }
                field("Task Prompt"; Rec."Task Prompt")
                {
                    MultiLine = true;
                }
            }
            group(Proposal)
            {
                Caption = 'Proposal';
                field("Agent Reasoning"; Rec."Agent Reasoning")
                {
                    MultiLine = true;
                }
                field("Proposed Comment"; Rec."Proposed Comment")
                {
                    MultiLine = true;
                }
            }
        }
    }
}
