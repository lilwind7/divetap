import Foundation

/// Recognize standalone references to missing history. Match the whole
/// instruction so a named record, condition or quoted control stays intact.
/// This is a preflight hint, not a semantic or authorization check.
enum Handoff {
    static func dependsOnHistory(_ text: String, selectedPage: Bool) -> Bool {
        let line = text.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?。！？"))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        if line.matches(#"\p{Han}"#) {
            let compact = line.replacingOccurrences(of: " ", with: "")
            func whole(_ phrase: String) -> Bool {
                compact.matches(#"\A(?:请|麻烦|帮我)?(?:再)?(?:\#(phrase))\z"#)
            }
            let past = "(?:刚才|刚刚|上次|之前|先前|上一步)"
            let action = "(?:看看|查看|检查|打开|点开|点击|点|复查|处理|查|看)(?:一下)?"
            let item = "(?:那个|这个|那一?|这一?|同一)(?:笔|条|个|行|项)?"
            let target = "(?:订单|记录|任务|按钮|项目|数据)"
            if whole("继续(?:\(past)的?(?:操作|任务|步骤|工作)?)?|照旧|再来一次|重复上一步")
                || whole("(?:按照?|依照|照着?)\(past)(?:说的|的?(?:要求|步骤|方式|那样))(?:做|操作|继续)?")
                || whole("(?:和|跟)?\(past)一样(?:做|操作)?")
                || whole("(?:还是|\(action))?(?:\(past)的?)?\(item)\(target)?")
            {
                return true
            }
            let page = "(?:页面|网页|标签页)"
            return !selectedPage && whole("(?:还是|\(action))(?:(?:\(past)的?)(?:\(item))?|\(item))\(page)")
        }

        func whole(_ phrase: String) -> Bool {
            line.matches(#"\A(?:please )?(?:\#(phrase))\z"#)
        }
        let past = "(?:previous|earlier|same)"
        let action = "(?:check|inspect|open|click|review|recheck|try)"
        let item = "(?:one|order|item|row|record|button)"
        if whole(
            "continue(?: where (?:we|you) left off| as before)?|(?:do )?(?:the )?same(?: thing)?(?: as before| as last time)?"
        )
            || whole("repeat (?:that|it|the (?:last|\(past)) step)|follow (?:the )?\(past) instructions")
            || whole("(?:do|\(action)) (?:it|that|that \(item)|the \(past) \(item))(?: again)?")
        {
            return true
        }
        return !selectedPage && whole("\(action) the \(past) (?:page|tab)(?: again)?")
    }
}
