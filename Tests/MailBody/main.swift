import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) } }
let id = UUID()
let prepared = MailBodyPreparation.prepare(html: "<img src=\"cid:photo%40example\"><img src=\"https://example.com/pixel\">", text: nil, messageID: id)
check(prepared.html.contains("mist-mail-cid://" + id.uuidString.lowercased() + "/photo@example"), "cid rewrite")
check(prepared.isHTML && prepared.html.contains("<img src=\"https://example.com/pixel\">"), "html mode keeps remote images")
let plain = MailBodyPreparation.prepare(html: nil, text: "<script>& \"quoted\"\nhttps://example.com/a?x=1&y=2\nmailto:me@example.com", messageID: id)
check(!plain.isHTML, "plain mode")
check(plain.html.contains("&lt;script&gt;&amp; &quot;quoted&quot;"), "plain escaping")
check(plain.html.contains("href=\"https://example.com/a?x=1&amp;y=2\""), "escaped link")
check(!plain.html.contains("href=\"mailto:"), "no mailto action")
check(plain.html.contains("white-space:pre-wrap"), "plain wrapping")
// The reader insets the web view's left side to the header's text edge; the page pads its right side, where the
// overlay scroll bar draws.
check(prepared.html.contains("body{margin:20px 0;") && plain.html.contains("body{margin:20px 0}"), "body keeps only vertical margins")
check(prepared.html.contains("html{background:white;color:black;--mist-gutter:20px;padding:0 var(--mist-gutter) 0 0!important}"), "html pads its right side")
check(plain.html.contains("--mist-gutter:20px;padding:0 var(--mist-gutter) 0 0!important}"), "plain text pads its right side")
// In dark mode HTML shows on the card: inverted by WebKit's color filter, unless it styles itself for dark mode.
check(MailBodyPreparation.prepare(html: "<p>x</p>", text: nil, messageID: id, dark: true).html.contains("html{-apple-color-filter:apple-invert-lightness();background:transparent;color:black;--mist-gutter:20px;"), "dark mode inverts plain HTML")
let darkAware = "<style>@media (prefers-color-scheme: dark) { body { color: #eee } }</style>"
check(MailBodyPreparation.prepare(html: darkAware, text: nil, messageID: id, textColor: "#eeeeee", dark: true).html.contains("html{color-scheme:dark;background:transparent;color:#eeeeee;"), "dark-aware HTML keeps its own styles")
check(!MailBodyPreparation.prepare(html: darkAware, text: nil, messageID: id).html.contains("color-scheme:dark"), "light mode ignores dark support")
for declared in ["<meta name=\"color-scheme\" content=\"light dark\">", "<meta name=\"supported-color-schemes\" content=\"light dark\">", "<style>:root{color-scheme: light dark}</style>", "<style>@media(prefers-color-scheme:dark){}</style>"] {
    check(MailBodyPreparation.declaresDarkMode(declared), "declares dark mode: \(declared)")
}
for undeclared in ["<meta name=\"color-scheme\" content=\"light\"><p>dark</p>", "<style>:root{color-scheme: light} .dark{}</style>", "<p>Dark roast coffee</p>"] {
    check(!MailBodyPreparation.declaresDarkMode(undeclared), "doesn't declare dark mode: \(undeclared)")
}
check(MailBodyPreparation.prepare(html: "<p>x</p>", text: nil, messageID: id, gutter: 20 / 0.75).html.contains("--mist-gutter:26.667px;"), "zoomed gutter in CSS pixels")
check(MailBodyPreparation.cssPixels(40) == "40px" && MailBodyPreparation.cssPixels(12.5) == "12.5px", "CSS pixel formatting")
func plainHTML(_ text: String) -> String {
    MailBodyPreparation.prepare(html: nil, text: text, messageID: id).html
}
let quote = "<div class=\"mist-quote\">"
check(plainHTML("New text\n> Older text\n> More").contains("New text" + quote + "&gt; Older text\n&gt; More"), "angle quotes start at first quoted line")
let attribution = plainHTML("New text\r\n\r\nOn Tuesday, Example Sender wrote:\r\n\r\n> Older text")
check(attribution.contains(quote + "On Tuesday, Example Sender wrote:\n\n&gt; Older text"), "preceding non-blank attribution joins quote")
for separator in ["-----Original Message-----", "-------- Original message --------"] {
    check(plainHTML("New text\n\(separator)\nEarlier text").contains(quote + separator + "\nEarlier text"), "original message separator")
}
for header in ["Sent: Monday", "Date: Monday"] {
    check(plainHTML("New text\nFrom: Example Sender\n\nTo: Ada\nSubject: Example\n\(header)\nEarlier text")
        .contains(quote + "From: Example Sender"), "From header with \(header) four lines below")
}
check(!plainHTML("New text\nFrom: city center to home\nWe'll arrive by 8.").contains(quote), "ordinary From line")
check(!plainHTML("New text\nFrom: city center\n1\n2\n3\n4\nDate: Monday").contains(quote), "faraway Date line")
check(!plainHTML("New text > older text").contains(quote), "greater-than sign mid-line")
check(plainHTML("> All quoted").contains(quote + "&gt; All quoted"), "quote at start remains detectable")
check(prepared.html.contains(MailBodyPreparation.quoteVisibility), "quote CSS is present for HTML")
for subject in ["Fwd: Notes", "fw：Notes", "TR: Notes", "WG： Notizen", "RV: Notas", "I: Note", "转发：会议", "轉寄: 會議"] {
    check(!MailBodyPreparation.canHideQuotes(subject: subject), "forward quotes remain visible")
}
check(MailBodyPreparation.canHideQuotes(subject: "Re: Fwd: Notes"), "reply keeps the original subject's prefix")
print("Mail body checks passed")
