"""Generate the Salesforce data model (custom objects + fields + permission set) from one table.

  .venv/bin/python tools/sf_model.py      # writes force-app/main/default/objects/** and permissionsets/**

Field spec: (api_name, type, label, extra)
types: text(len) | long(len) | num(p,s) | check(default) | date | dt | url | pick([values]) | lookup(Object)
"""
from __future__ import annotations

from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent / "force-app" / "main" / "default"

OBJECTS = {
    "Episode__c": ("Episode", "Episodes", "Text", [
        ("Status__c", "pick", "Status", ["Planned", "Writing", "In Review", "Approved", "Rendering", "Rendered",
                                         "Ready", "Held", "Rejected", "Posted", "Failed"]),
        ("Kind__c", "pick", "Kind", ["scam", "explainer"]),
        ("Topic__c", "text", "Topic", 255), ("Tech__c", "text", "Tech", 255), ("Hook__c", "text", "Hook", 255),
        ("Script_JSON__c", "long", "Script JSON", 131072),
        ("Signal__c", "lookup", "Scam Signal", "Scam_Signal__c"),
        ("Score_Funny__c", "num", "Funny Score", (4, 1)), ("Score_Clarity__c", "num", "Clarity Score", (4, 1)),
        ("Score_Hook__c", "num", "Hook Score", (4, 1)), ("Score_Overall__c", "num", "Overall Score", (4, 1)),
        ("Critic_JSON__c", "long", "Critic JSON", 32768),
        ("Fact_OK__c", "check", "Facts OK", False), ("Fact_JSON__c", "long", "Fact Check JSON", 32768),
        ("Decision__c", "pick", "Showrunner Decision", ["approve", "rewrite", "hold", "reject", "rerender", "ready"]),
        ("Decision_Reason__c", "text", "Decision Reason", 255),
        ("Rewrite_Count__c", "num", "Rewrites", (3, 0)), ("Render_Attempts__c", "num", "Render Attempts", (3, 0)),
        ("Video_URL__c", "url", "Video URL"), ("Cover_URL__c", "url", "Cover URL"),
        ("Run_URL__c", "url", "Render Run URL"),
        ("Duration__c", "num", "Duration (s)", (5, 2)), ("Craft_Pass__c", "check", "Craft QA Pass", False),
        ("QA_JSON__c", "long", "QA JSON", 32768), ("Voice_Fallback__c", "check", "Fallback Voice Used", False),
        ("IG_Caption__c", "long", "Instagram Caption", 4000), ("YT_Title__c", "text", "YouTube Title", 255),
        ("YT_Description__c", "long", "YouTube Description", 6000), ("YT_Tags__c", "long", "YouTube Tags", 2000),
        ("Is_Test__c", "check", "Test Episode", True),
        ("Owner_Approved__c", "check", "Owner Approved", False),
        ("Scheduled_For__c", "dt", "Scheduled For"), ("Posted_At__c", "dt", "Posted At"),
        ("Log__c", "long", "Pipeline Log", 32768),
        ("News_Date__c", "date", "News Date"), ("News_Source__c", "text", "News Source", 255),
        ("News_URL__c", "url", "News URL"),
        ("Feedback__c", "long", "Feedback for Writer", 16000),
        ("Scout_Attempts__c", "num", "Scout Attempts", (3, 0)),
        ("Explainer_Topic__c", "text", "Explainer Topic", 255),
    ]),
    "Scam_Signal__c": ("Scam Signal", "Scam Signals", "Text", [
        ("Title__c", "text", "Title", 255), ("Summary__c", "long", "Summary", 8000),
        ("Source_Name__c", "text", "Source Name", 255), ("URL__c", "url", "URL"),
        ("Published__c", "date", "Published"), ("Kind__c", "pick", "Kind", ["scam", "tech"]),
        ("Cluster_Key__c", "text", "Cluster Key", 255), ("Related_JSON__c", "long", "Related Reports JSON", 32768),
        ("Official__c", "check", "Official Source", False),
        ("Status__c", "pick", "Status", ["New", "Picked", "Verified", "Rejected", "Used", "Stale"]),
        ("Score__c", "num", "Scout Score", (4, 1)), ("Scout_Notes__c", "text", "Scout Notes", 255),
        ("Verdict_JSON__c", "long", "Fact Verdict JSON", 32768), ("Facts_OK__c", "check", "Facts OK", False),
        ("Ext_Key__c", "text", "External Key", 255, {"unique": True, "external": True}),
    ]),
    "Source__c": ("Source", "Sources", "Text", [
        ("Domain__c", "text", "Domain", 255), ("Trust__c", "num", "Trust (1-5)", (1, 0)),
        ("Official__c", "check", "Official", False), ("Feed_URL__c", "url", "Feed URL"),
        ("Active__c", "check", "Active", True), ("Notes__c", "text", "Notes", 255),
    ]),
    "Character__c": ("Character", "Characters", "Text", [
        ("Key__c", "text", "Key", 40, {"unique": True, "external": True}),
        ("Gemini_Voice__c", "text", "Gemini Voice", 60), ("Kokoro_Voice__c", "text", "Kokoro Voice", 60),
        ("Speed__c", "num", "Speech Speed", (3, 2)), ("Persona__c", "long", "Persona", 4000),
        ("Traits__c", "long", "Traits", 4000), ("Color__c", "text", "Colour", 20),
    ]),
    "Topic_Memory__c": ("Topic Memory", "Topic Memories", "Text", [
        ("Topic__c", "text", "Topic", 255), ("Tech__c", "text", "Tech", 255),
        ("Episode__c", "lookup", "Episode", "Episode__c"), ("Covered_On__c", "date", "Covered On"),
        ("Keywords__c", "text", "Keywords", 255),
    ]),
    "Social_Post__c": ("Social Post", "Social Posts", "Text", [
        ("Episode__c", "lookup", "Episode", "Episode__c"),
        ("Platform__c", "pick", "Platform", ["Instagram", "YouTube", "Facebook"]),
        ("Status__c", "pick", "Status", ["Queued", "Posted", "Failed", "Blocked"]),
        ("External_Id__c", "text", "External Id", 255), ("Permalink__c", "url", "Permalink"),
        ("Posted_At__c", "dt", "Posted At"), ("Error__c", "text", "Error", 255),
        ("Views__c", "num", "Views", (12, 0)), ("Likes__c", "num", "Likes", (10, 0)),
        ("Comments__c", "num", "Comments", (10, 0)), ("Shares__c", "num", "Shares", (10, 0)),
        ("Saves__c", "num", "Saves", (10, 0)), ("Avg_View_Pct__c", "num", "Avg % Viewed", (5, 1)),
        ("Watch_Time_Min__c", "num", "Watch Time (min)", (12, 1)), ("Metrics_At__c", "dt", "Metrics At"),
    ]),
    "Agent_Lesson__c": ("Agent Lesson", "Agent Lessons", "Text", [
        ("Agent__c", "pick", "Agent", ["Scout", "FactChecker", "Writer", "Critic", "Showrunner", "Strategist", "All"]),
        ("Lesson__c", "long", "Lesson", 4000), ("Evidence__c", "long", "Evidence", 8000),
        ("Active__c", "check", "Active", True), ("Expires__c", "date", "Expires"),
    ]),
    "Playbook__c": ("Playbook", "Playbooks", "Text", [
        ("Posting_Enabled__c", "check", "Posting Enabled", False), ("Paused__c", "check", "Paused (stops all posting)", False),
        ("Auto_Approve__c", "check", "Auto-approve Reels", False),
        ("Post_Times_IST__c", "text", "Post Times (IST, comma separated)", 100),
        ("Reels_Per_Day__c", "num", "Reels per Day", (2, 0)), ("Scam_Mix_Pct__c", "num", "Scam Mix %", (3, 0)),
        ("Max_Posts_24h__c", "num", "Max Posts per 24h", (2, 0)), ("Min_Gap_Min__c", "num", "Min Gap (minutes)", (4, 0)),
        ("Goals__c", "long", "Goals", 8000), ("Audience__c", "long", "Audience", 8000),
        ("Strategy_Notes__c", "long", "Strategy Notes (Strategist)", 16000),
        ("Models_JSON__c", "long", "Agent Models JSON", 2000),
        ("Test_Requested__c", "check", "Test Episode Requested", False),
        ("Agent_Updated__c", "dt", "Last Strategist Update"),
    ]),
    "Agent_Run__c": ("Agent Run", "Agent Runs", "AutoNumber", [
        ("Agent__c", "text", "Agent", 40), ("Status__c", "pick", "Status", ["ok", "error", "skipped"]),
        ("Episode__c", "lookup", "Episode", "Episode__c"), ("Signal__c", "lookup", "Signal", "Scam_Signal__c"),
        ("Model__c", "text", "Model", 120), ("Summary__c", "text", "Summary", 255),
        ("Output__c", "long", "Output", 32768), ("Error__c", "text", "Error", 255),
        ("Duration_Ms__c", "num", "Duration (ms)", (9, 0)),
    ]),
    "Usage_Ledger__c": ("Usage Ledger", "Usage Ledgers", "Text", [
        ("Day_Key__c", "text", "Day (UTC)", 10, {"unique": True, "external": True}),
        ("Neurons__c", "num", "Cloudflare Neurons", (8, 0)), ("TTS_Calls__c", "num", "Gemini TTS Calls", (6, 0)),
        ("LLM_Calls__c", "num", "LLM Calls", (6, 0)),
    ]),
}


def field_xml(api, typ, label, extra, obj=""):
    opts = extra[1] if isinstance(extra, tuple) and len(extra) == 2 and isinstance(extra[1], dict) else {}
    x = [f"<fullName>{api}</fullName>", f"<label>{escape(label)}</label>"]
    if typ == "text":
        ln = extra if isinstance(extra, int) else extra[0]
        x += ["<type>Text</type>", f"<length>{ln}</length>"]
    elif typ == "long":
        x += ["<type>LongTextArea</type>", f"<length>{extra}</length>", "<visibleLines>6</visibleLines>"]
    elif typ == "num":
        p, s = extra
        x += ["<type>Number</type>", f"<precision>{p + s}</precision>", f"<scale>{s}</scale>"]
    elif typ == "check":
        x += ["<type>Checkbox</type>", f"<defaultValue>{'true' if extra else 'false'}</defaultValue>"]
    elif typ == "date":
        x += ["<type>Date</type>"]
    elif typ == "dt":
        x += ["<type>DateTime</type>"]
    elif typ == "url":
        x += ["<type>Url</type>"]
    elif typ == "pick":
        vals = "".join(f"<value><fullName>{escape(v)}</fullName><default>false</default>"
                       f"<label>{escape(v)}</label></value>" for i, v in enumerate(extra))
        x += ["<type>Picklist</type>", f"<valueSet><restricted>true</restricted><valueSetDefinition><sorted>false</sorted>"
                                       f"{vals}</valueSetDefinition></valueSet>"]
    elif typ == "lookup":
        rel = obj.replace("__c", "") + "_" + api.replace("__c", "s")  # unique per parent object
        x += ["<type>Lookup</type>", f"<referenceTo>{extra}</referenceTo>", "<deleteConstraint>SetNull</deleteConstraint>",
              f"<relationshipName>{rel}</relationshipName>", f"<relationshipLabel>{escape(label)}s</relationshipLabel>"]
    return x


def write():
    perms, fperms = [], []
    for obj, (label, plural, name_type, fields) in OBJECTS.items():
        d = ROOT / "objects" / obj
        (d / "fields").mkdir(parents=True, exist_ok=True)
        name = ("<nameField><label>Name</label><type>Text</type></nameField>" if name_type == "Text" else
                "<nameField><label>Number</label><type>AutoNumber</type><displayFormat>RUN-{00000}</displayFormat></nameField>")
        (d / f"{obj}.object-meta.xml").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<CustomObject xmlns="http://soap.sforce.com/2006/04/metadata">
    <deploymentStatus>Deployed</deploymentStatus>
    <enableActivities>false</enableActivities>
    <enableHistory>false</enableHistory>
    <enableReports>true</enableReports>
    <enableSearch>true</enableSearch>
    <label>{label}</label>
    {name}
    <pluralLabel>{plural}</pluralLabel>
    <sharingModel>ReadWrite</sharingModel>
</CustomObject>
""")
        perms.append(f"<objectPermissions><allowCreate>true</allowCreate><allowDelete>true</allowDelete><allowEdit>true</allowEdit>"
                     f"<allowRead>true</allowRead><modifyAllRecords>true</modifyAllRecords><object>{obj}</object>"
                     f"<viewAllRecords>true</viewAllRecords></objectPermissions>")
        for f in fields:
            api, typ, label = f[0], f[1], f[2]
            extra = f[3] if len(f) > 3 else None
            opts = f[4] if len(f) > 4 else {}
            x = field_xml(api, typ, label, extra, obj)
            if opts.get("unique"):
                x.append("<unique>true</unique><caseSensitive>false</caseSensitive>")
            if opts.get("external"):
                x.append("<externalId>true</externalId>")
            (d / "fields" / f"{api}.field-meta.xml").write_text(
                '<?xml version="1.0" encoding="UTF-8"?>\n<CustomField xmlns="http://soap.sforce.com/2006/04/metadata">\n    '
                + "\n    ".join(x) + "\n</CustomField>\n")
            if typ != "check" or True:
                if not opts.get("required"):
                    fperms.append(f"<fieldPermissions><editable>true</editable><field>{obj}.{api}</field>"
                                  f"<readable>true</readable></fieldPermissions>")
    ps = ROOT / "permissionsets"
    ps.mkdir(parents=True, exist_ok=True)
    classes = ["PviApi", "PviAdminController", "PviAgents", "PviLlm", "PviFlow", "PviGuard", "PviScheduler", "PviJson",
               "PviValidator", "PviFlowJob", "PviStrategyJob"]
    cls = "".join(f"<classAccesses><apexClass>{c}</apexClass><enabled>true</enabled></classAccesses>" for c in classes)
    tabs = "".join(f"<tabSettings><tab>{o}</tab><visibility>Visible</visibility></tabSettings>"
                   for o in ("Episode__c", "Scam_Signal__c", "Playbook__c", "Agent_Run__c"))
    (ps / "PVI_Admin.permissionset-meta.xml").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<PermissionSet xmlns="http://soap.sforce.com/2006/04/metadata">
    {cls}
    <description>Papa vs Internet: full access for the owner and the GitHub pipeline (integration).</description>
    {''.join(sorted(fperms))}
    <hasActivationRequired>false</hasActivationRequired>
    <label>PVI Admin</label>
    {''.join(perms)}
    {tabs}
</PermissionSet>
""")
    print("objects:", len(OBJECTS), "fields:", sum(len(v[3]) for v in OBJECTS.values()))


if __name__ == "__main__":
    write()
