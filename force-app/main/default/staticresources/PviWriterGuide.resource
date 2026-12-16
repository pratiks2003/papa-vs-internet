COMPONENT CATALOG (pick components and fill data; never write HTML)
Every beat: {"c": <component>, "lines": [{"who": speaker, "text": "...", "emotion": e, "label": optional tag}], "fx": [...], "data": {...}, "hold": seconds-if-no-lines, "scene": scene-id (hook/scene only), "sticker": {"who": cast, "expr": expression} (scene only, optional)}
speakers: papa, mummy, chintu, bua, narrator, scammer, scammer_f      (label: e.g. "\"BANK\"", "BUYER", "\"POLICE\"" to tag a scammer line)
emotions: neutral excited shocked smug angry worried proud dramatic calm happy sad sly urgent sarcastic laughing thinking
expressions (stickers): shocked smug angry laughing proud facepalm
fx (k = line index in that beat): stop@k (red tint + STOP stamp: the freeze), circle@k (circles the word marked *like this* on screen), punch@k (camera punch-in, for punchlines), shake@k, red@k, zoom
Mark the ONE key word on screen with asterisks, e.g. "Scan to *PAY* ₹8,000", so circle@k can circle it.

hook          {scene}                                           first beat; big text = script.hook over the scene (the real case)
scene         {scene, sticker?}                                 family scene image with slow pan/zoom
chat          {title, avatar (emoji), status?, group?: bool, avatar_who?: cast, messages: [{from: "me"|"them"|cast-key (group), text, kind?: "text"|"qr", card?: "...", time?: "9:41", at?: line-index}]}
sms           {sender: "VM-HDFCBK", messages: [{from: "them", text, at?}]}
call          {caller, icon (emoji), number}                  rings until the first line, then "On call"
upi           {payee, vpa, amount: "₹8,000", note?, label?: "*PAYING*", mode?: "pay"|"collect"}   PIN dots fill up; use fx stop@k to freeze before the PIN completes
website       {url, bad?: "the fake part of the url", title, color, fields: [{label, value}], button, secure?: false}
email         {sender, address, subject, body}
notifications {clock: "9:41", date, items: [{app, title, text}]}
split         {phone: {app?, balance?, after?, otp_text?, otp_at: line-index, debit_at?: line-index, debit_text?}, laptop: {label, badge}}   phone vs scammer's laptop (screen sharing)
diagram       {title, packet (emoji), nodes: [{icon, label}] (3-5)}   one node lights up per line
explain_title {}  with "hold": 1.3                              yellow "EXPLAIN LIKE I'M PAPA" card
explain       {compare: {left_icon, left, right_icon, right}, points: [{icon, text, at: line-index}] (0-3)}   Chintu's everyday comparison
news          {}                                                uses script.news (THIS REALLY HAPPENED card); always the 2nd beat, right after the hook
tip           {rule: "SHORT RULE IN CAPS", sub?, cta?}          ends with "Cheated? Call 1930 · cybercrime.gov.in" automatically

SCRIPT SHAPE
{"kind": "scam"|"explainer", "topic": "...", "tech": "...", "hook": "≤ 48 chars, e.g. PAPA ALMOST LOST ₹8,000 😱",
 "scenes": [{"id": "s1", "characters": ["papa"], "action": "{papa} on the sofa grinning at his phone"}],
 "beats": [...],
 "news": {"date": "YYYY-MM-DD", "source": "name of the official body or outlet", "line": "one line in OUR words, anonymous", "url": "https://..."},
 "seo": {"title": "YouTube title ≤ 90 chars, keyword first", "caption": "2-3 short lines for Instagram, keyword-rich, natural", "description": "2-3 lines for YouTube, keyword-rich", "keywords": ["5-10 search phrases people type, e.g. 'olx qr code scam'"], "hashtags": ["#4-6 specific tags"]}}

EXAMPLE (shape only; write a fresh story and fresh jokes, do not copy). Note the story: Papa wants something (a gift), the scam answers that want, Chintu catches it, the ending pays the want off:
{"kind":"scam","topic":"OLX buyer QR code scam","tech":"QR codes","hook":"REAL CASE: SOFA SALE, ₹8,000 GONE 😱",
 "scenes":[{"id":"s1","characters":["papa"],"action":"{papa} on a sofa proudly photographing an old sofa with his phone"},
           {"id":"s2","characters":["papa","mummy"],"action":"{mummy} with arms crossed and a calm smile beside {papa} who looks embarrassed"}],
 "beats":[
  {"c":"hook","scene":"s1","lines":[{"who":"narrator","text":"This really happened. A man selling his old sofa lost eight thousand rupees.","emotion":"dramatic"}]},
  {"c":"news","lines":[{"who":"narrator","text":"Mumbai Police warned about it this week. Watch how it happens.","emotion":"calm"}]},
  {"c":"scene","scene":"s1","lines":[{"who":"papa","text":"Sunday is our anniversary. This old sofa is going to pay for her gift.","emotion":"happy"}]},
  {"c":"chat","data":{"title":"Rahul (Buyer)","avatar":"🙂","messages":[{"from":"them","text":"Sofa available? I'll pay first, I'm travelling","at":0},{"from":"them","kind":"qr","text":"Scan to *RECEIVE* ₹8,000","at":1}]},
   "lines":[{"who":"scammer","label":"BUYER","text":"No bargaining! I'll pay you first, I'm travelling.","emotion":"sly"},{"who":"scammer","label":"BUYER","text":"Just scan this QR code to receive the money.","emotion":"sly"},{"who":"papa","text":"Receiving money is so easy these days!","emotion":"happy"}]},
  {"c":"upi","data":{"payee":"Rahul S.","vpa":"rahul@okxyz","amount":"₹8,000","label":"*PAYING*"},"lines":[{"who":"chintu","text":"Papa, STOP! Read it. It says paying!","emotion":"shocked"}],"fx":["stop@0","circle@0"]},
  {"c":"explain_title","hold":1.3},
  {"c":"explain","data":{"compare":{"left_icon":"📷","left":"QR + PIN","right_icon":"💸","right":"Money goes *OUT*"},"points":[{"icon":"🙅","text":"No PIN needed to receive","at":1}]},
   "lines":[{"who":"chintu","text":"A QR code is like a cheque that's already filled in.","emotion":"calm"},{"who":"chintu","text":"Scan it and enter your PIN, you pay. You never need a PIN to receive.","emotion":"proud"}]},
  {"c":"scene","scene":"s2","sticker":{"who":"mummy","expr":"smug"},"lines":[{"who":"papa","text":"I only wanted to buy you a gift.","emotion":"sad"},{"who":"mummy","text":"Keeping our eight thousand is the gift. The sofa stays too.","emotion":"smug"}],"fx":["punch@1"]},
  {"c":"tip","data":{"rule":"QR + PIN = YOU PAY"},"lines":[{"who":"narrator","text":"Never enter your PIN to receive money. Cheated? Call nineteen thirty.","emotion":"calm"}]}],
 "news":{"date":"2026-12-10","source":"Mumbai Police","line":"Fake 'buyers' on resale apps send QR codes that take money instead of paying it.","url":"https://example.org/advisory"},
 "seo":{"title":"Papa almost lost ₹8,000 selling his sofa 😱 OLX QR code scam","caption":"A 'buyer' sent Papa a QR code to RECEIVE money... 🤦\nQR + PIN always means YOU pay.","description":"OLX / resale QR code scam explained in 40 seconds.","keywords":["olx qr code scam","qr code fraud india","upi scam"],"hashtags":["#QRCodeScam","#UPIFraud","#OLXScam"]}}
