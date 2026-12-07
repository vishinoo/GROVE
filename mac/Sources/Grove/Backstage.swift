/*
  Another AI, asked out of sight.

  A hand-off used to be a browser job like any other: a tab in their window,
  the agent typing into ChatGPT in front of them, a yes before it sent, and a
  minute of someone else's answer streaming across the screen they were
  trying to use. For a whole job handed over that was tolerable. For one step
  of a bigger one — "email Priya a picture of a dog surfing" — it was the
  wrong shape twice over: the picture is a means, not the thing they asked
  for, and watching Gemini draw it is not watching their email get sent.

  So a step that needs another AI happens backstage: in a background tab of
  their Chrome that is never made the active one, under their own sign-ins.
  The prompt is typed and sent by code, the answer is waited for by watching
  it stop growing, and what comes back — words, or a picture saved to
  Downloads and put on the clipboard — goes back into the job. No model call
  is spent on any of it; the moves are always the same three.

  No yes in front of it, unlike the visible hand-off it replaces. Nothing
  here reaches a person or spends money: it is a question asked of their own
  account, which they can read in that site's history afterwards. The step
  that does reach someone — the email going out — still waits for a yes.

  What it is not: a way into any site. Only the assistants listed here, whose
  boxes and answers it knows how to find.
*/

import AppKit

enum Backstage {
  struct Made {
    var text: String
    var image: URL?
  }

  /** The chat sites it can drive. Higgsfield makes video, which is minutes and a download; it stays a visible job. */
  static let sites: [String: String] = [
    "chatgpt": "https://chatgpt.com/",
    "gemini": "https://gemini.google.com/app",
    "claude": "https://claude.ai/new",
  ]

  /*
    Where it happens: a tab at the end of their front Chrome window, never
    made the active one.

    The first version made a window of Grove's own and minimised it. Measured,
    both halves were wrong: AppleScript's `make new window` brings Chrome to
    the front — VS Code in front, Chrome in front a moment later — which is
    the exact thing this file exists to prevent; and the minimised window was
    gone four seconds after the prompt was sent, before any answer arrived.
    A background tab is what "invisible" means in a browser: Chrome is not
    activated, their tab stays the one on show, and the page still runs —
    measured, ChatGPT answered in a hidden tab in two seconds.
  */
  private static func openTab(_ url: String) async -> String? {
    let (ok, out) = await keepingFront {
      await Browser.run("""
      tell application "Google Chrome"
        if (count of windows) is 0 then
          set w to make new window
          set minimized of w to true
          set t to active tab of w
          set URL of t to "\(url)"
        else
          set w to window 1
          set keep to active tab index of w
          set t to make new tab at end of tabs of w with properties {URL:"\(url)"}
          set active tab index of w to keep
        end if
        return ((id of w) as string) & "," & ((id of t) as string)
      end tell
      """, limit: 15)
    }
    let ids = out.split(separator: ",")
    guard ok, ids.count == 2 else {
      Log.say("backstage: could not open a tab — \(out.prefix(120))")
      return nil
    }
    return "tab id \(ids[1]) of window id \(ids[0])"
  }

  /**
    Whatever was in front before is in front after. Chrome is never meant to
    come forward for any of this; if it does anyway, it is sent back at once,
    by process id through System Events (the AppKit call reports success and
    does nothing — see Browser.borrow).
  */
  static func keepingFront<T>(_ body: () async -> T) async -> T {
    let was = NSWorkspace.shared.frontmostApplication
    let result = await body()
    try? await Task.sleep(nanoseconds: 150_000_000)
    if let was, !was.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier != was.processIdentifier,
       was.bundleIdentifier != Bundle.main.bundleIdentifier {
      _ = await Browser.run("tell application \"System Events\" to set frontmost of (first application process whose unix id is \(was.processIdentifier)) to true")
      Log.say("backstage: Chrome came forward; gave the front back to \(was.localizedName ?? "their app")")
    }
    return result
  }

  static func js(_ ref: String, _ code: String, limit: Int = 12) async -> String {
    let (ok, out) = await Browser.run("tell application \"Google Chrome\" to execute \(ref) javascript \(Browser.quoted(code))", limit: limit)
    return ok ? out : ""
  }

  /** A JavaScript string literal, newlines and quotes intact. */
  private static func literal(_ s: String) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
    let array = String(data: data, encoding: .utf8) ?? "[\"\"]"
    return String(array.dropFirst().dropLast())
  }

  private static func close(_ ref: String) async {
    _ = await Browser.run("tell application \"Google Chrome\" to close \(ref)")
  }

  /** The box to type into, found the same way on all three. */
  private static let typeIn = """
  (function(p){
    var picks=['#prompt-textarea','rich-textarea div[contenteditable="true"]','div.ql-editor[contenteditable="true"]','div.ProseMirror[contenteditable="true"]','div[contenteditable="true"]','textarea'];
    var el=null;for(var i=0;i<picks.length&&!el;i++){el=document.querySelector(picks[i]);}
    if(!el)return 'nobox';
    el.focus();
    if(el.tagName==='TEXTAREA'){var set=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set;set.call(el,p);el.dispatchEvent(new Event('input',{bubbles:true}));}
    else{
      var ok=false;try{document.execCommand('selectAll',false,null);ok=document.execCommand('insertText',false,p);}catch(e){}
      if(!ok||(el.innerText||'').trim().length<Math.min(10,p.length)){el.innerHTML='';p.split('\\n').forEach(function(line){var d=document.createElement('p');d.textContent=line;el.appendChild(d);});el.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:p}));}
    }
    return 'typed:'+(el.innerText||el.value||'').length;
  })
  """

  private static let send = """
  (function(){
    var b=document.querySelector('[data-testid="send-button"],button[aria-label="Send message"],button.send-button,button[aria-label*="Send" i]');
    if(b&&!b.disabled&&b.getAttribute('aria-disabled')!=='true'){b.click();return 'sent';}
    if(b)return 'disabled';
    var el=document.activeElement;
    if(el){['keydown','keypress','keyup'].forEach(function(t){el.dispatchEvent(new KeyboardEvent(t,{key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true}));});return 'enter';}
    return 'nosend';
  })()
  """

  /** The latest answer: its words, whether it is still being written, and any pictures in it. */
  private static let read = """
  (function(){
    var picks=['[data-chatgpt-assistant-response]','[data-message-author-role="assistant"]','model-response','.font-claude-message','[data-is-streaming]'];
    var nodes=[];for(var i=0;i<picks.length&&!nodes.length;i++){nodes=document.querySelectorAll(picks[i]);}
    var last=nodes.length?nodes[nodes.length-1]:null;
    var stop=!!document.querySelector('[data-testid="stop-button"],button[aria-label*="Stop" i]');
    var imgs=last?Array.prototype.slice.call(last.querySelectorAll('img')).filter(function(i){return i.naturalWidth>=256||i.width>=200;}).map(function(i){return i.currentSrc||i.src;}):[];
    var gate=/sign in|log in|sign up/i.test((document.body?document.body.innerText:'').slice(0,600))&&!document.querySelector('#prompt-textarea,rich-textarea,div.ProseMirror');
    var text=last?last.innerText.replace(/^\\s*(ChatGPT|Gemini|Claude) said:?\\s*/i,''):'';
    return JSON.stringify({n:nodes.length,text:text,stop:stop,imgs:imgs,gate:gate});
  })()
  """

  /**
    Ask one of them, and wait for the whole answer.

    `image` waits for a picture as well as for the words to stop, because
    Gemini says "here's your image" a good while before the image arrives.
  */
  static func ask(_ ai: String, prompt: String, image: Bool) async -> (made: Made?, why: String) {
    guard let url = sites[ai.lowercased()] else { return (nil, "\(ai) can't be asked from here; use it as a visible job") }
    guard let ref = await openTab(url) else { return (nil, "Chrome would not open a tab for it") }
    Log.say("backstage: \(ai) — \(prompt.prefix(80))")
    var keep = false
    defer { if !keep { Task { await close(ref) } } }

    // The box, once the app behind the page has drawn it.
    var typed = ""
    for _ in 0..<20 {
      try? await Task.sleep(nanoseconds: 750_000_000)
      typed = await js(ref, typeIn + "(\(literal(prompt)))")
      if typed.hasPrefix("typed:") { break }
      let state = await js(ref, read)
      if state.contains("\"gate\":true") { return (nil, "they are not signed in to \(ai) in Chrome") }
    }
    guard typed.hasPrefix("typed:") else {
      Log.say("backstage: \(ai) — no message box (\(typed.prefix(40)))")
      return (nil, "\(ai)'s message box never appeared")
    }
    var sent = ""
    for _ in 0..<8 {
      try? await Task.sleep(nanoseconds: 500_000_000)
      sent = await js(ref, send)
      if sent == "sent" || sent == "enter" { break }
    }
    Log.say("backstage: \(ai) — \(typed), \(sent)")
    guard sent == "sent" || sent == "enter" else { return (nil, "\(ai) would not take the message (\(sent))") }

    // Watched, not thought about: one read every second and a half.
    let until = Date().addingTimeInterval(image ? 180 : 150)
    var last = "", quiet = 0
    var answer: [String: Any] = [:]
    while Date() < until {
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      let raw = await js(ref, read)
      guard let data = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
      answer = o
      let text = (o["text"] as? String) ?? ""
      let stop = (o["stop"] as? Bool) ?? false
      let imgs = (o["imgs"] as? [String]) ?? []
      if text.count < 2 || stop { quiet = 0; last = text; continue }
      if text == last { quiet += 1 } else { quiet = 0; last = text }
      if quiet >= 2 && (!image || !imgs.isEmpty) { break }
      if quiet >= 8 { break }  // a picture that never came is said, not waited for forever
    }
    let text = ((answer["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var file: URL?
    if image, let src = (answer["imgs"] as? [String])?.last {
      file = await save(src, from: ref, about: prompt)
      if file == nil { keep = true }  // left open so they can save it themselves
    }
    if text.isEmpty && file == nil {
      Log.say("backstage: \(ai) — nothing came back (\(answer["n"] ?? 0) replies on the page)")
      return (nil, "\(ai) did not answer in time")
    }
    if image && file == nil {
      return (Made(text: text, image: nil), "the picture could not be copied out of \(ai); its tab is left open in a background tab in Chrome")
    }
    Log.say("backstage: \(ai) answered, \(text.count) characters\(file.map { ", picture at \($0.lastPathComponent)" } ?? "")")
    return (Made(text: text, image: file), "")
  }

  /**
    The picture, out of the page and onto disk and the clipboard.

    Read inside the page first, where their sign-in already applies; a
    picture the page will not hand over is fetched directly, which works for
    the public addresses these sites mostly serve their pictures from.
  */
  private static func save(_ src: String, from ref: String, about prompt: String) async -> URL? {
    var bytes: Data?
    _ = await js(ref, """
    (function(src){window.__groveImg='';var done=function(v){window.__groveImg=v;};
      fetch(src).then(function(r){return r.blob();}).then(function(b){var f=new FileReader();f.onload=function(){done(f.result);};f.readAsDataURL(b);})
      .catch(function(){try{var im=Array.prototype.slice.call(document.images).filter(function(i){return (i.currentSrc||i.src)===src;})[0];var c=document.createElement('canvas');c.width=im.naturalWidth;c.height=im.naturalHeight;c.getContext('2d').drawImage(im,0,0);done(c.toDataURL('image/png'));}catch(e){done('error');}});
      return 'ok';})(\(literal(src)))
    """)
    for _ in 0..<20 {
      try? await Task.sleep(nanoseconds: 500_000_000)
      let size = Int(await js(ref, "String((window.__groveImg||'').length)")) ?? 0
      if size == 5 { break }  // "error"
      guard size > 100 else { continue }
      var whole = ""
      var at = 0
      while at < size {
        whole += await js(ref, "window.__groveImg.substr(\(at), 400000)", limit: 20)
        at += 400000
      }
      if let comma = whole.firstIndex(of: ",") { bytes = Data(base64Encoded: String(whole[whole.index(after: comma)...])) }
      break
    }
    if bytes == nil, src.hasPrefix("http"), let url = URL(string: src), let (data, response) = try? await URLSession.shared.data(from: url),
       (response as? HTTPURLResponse)?.statusCode == 200 {
      bytes = data
    }
    guard let bytes, let picture = NSImage(data: bytes) else {
      Log.say("backstage: the picture could not be read out of the page")
      return nil
    }
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Grove", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let name = prompt.lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
      .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40)
    let file = folder.appendingPathComponent("\(name.isEmpty ? "image" : String(name))-\(Int(Date().timeIntervalSince1970) % 100000).png")
    guard let tiff = picture.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
          (try? png.write(to: file)) != nil else { return nil }
    await MainActor.run { onClipboard(file, picture) }
    return file
  }

  /** What a whole job handed to one of them is, riding above the goal (Agent.start). */
  static func note(for delegate: Delegates.Delegate, task: String) -> String {
    """
    This job goes to \(delegate.name), asked out of sight: your first move is {"action":"ai","ai":"\(delegate.id)","prompt":"\(task.replacingOccurrences(of: "\"", with: "'"))"} — their request word for word, not shortened, improved or answered by you. Add "want":"image" when they asked for a picture. It runs in a hidden window and comes back with the answer.
    Then, if they asked for the result to go somewhere (an email, a message, a doc), carry on and put it there. Otherwise reply done with what \(delegate.name) said: in full when it is a few paragraphs or less, otherwise what it concluded, as theirs to use. Never your own answer in its place.
    """
  }

  /** On the clipboard both as a picture and as the file, so an email body and an attachment box each take it. */
  @MainActor static func onClipboard(_ file: URL, _ picture: NSImage) {
    let board = NSPasteboard.general
    board.clearContents()
    board.writeObjects([file as NSURL, picture])
  }
}
