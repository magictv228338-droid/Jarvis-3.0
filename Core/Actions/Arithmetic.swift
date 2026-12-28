import Foundation

// Small numeric grammar. No evaluator, scripting bridge, variables or function calls.
private struct Expression {
  enum Issue: Error { case invalid, divisionByZero, overflow }
  let chars: [Character]
  var index = 0

  mutating func take(_ token: Character) -> Bool {
    while index < chars.count && chars[index] == " " { index += 1 }
    guard index < chars.count, chars[index] == token else { return false }
    index += 1
    return true
  }
  func checked(_ n: Double) throws -> Double {
    guard n.isFinite, abs(n) <= 1e15 else { throw Issue.overflow }
    return n
  }
  mutating func atom(_ depth: Int) throws -> Double {
    guard depth < 16 else { throw Issue.invalid }
    let sign = take("-") ? -1.0 : 1.0
    if take("(") {
      let n = try sum(depth + 1)
      guard take(")") else { throw Issue.invalid }
      return n * sign
    }
    let start = index
    while index < chars.count && (chars[index].isNumber || chars[index] == ".") { index += 1 }
    guard index > start, let value = Double(String(chars[start..<index])) else {
      throw Issue.invalid
    }
    guard abs(value) <= 1e12 else { throw Issue.overflow }
    return value * sign
  }
  mutating func product(_ depth: Int) throws -> Double {
    var n = try atom(depth)
    while true {
      if take("*") {
        n = try checked(n * atom(depth))
      } else if take("/") {
        let d = try atom(depth)
        guard d != 0 else { throw Issue.divisionByZero }
        n = try checked(n / d)
      } else {
        return n
      }
    }
  }
  mutating func sum(_ depth: Int) throws -> Double {
    var n = try product(depth)
    while true {
      if take("+") {
        n = try checked(n + product(depth))
      } else if take("-") {
        n = try checked(n - product(depth))
      } else {
        return n
      }
    }
  }
  mutating func run() throws -> Double {
    let n = try sum(0)
    guard index == chars.count else { throw Issue.invalid }
    return n
  }
}

extension Router {
  func arithmetic(_ line: String) -> Command? {
    let prefix = line.prefixMatch(of: /^(?:посчитай|вычисли|сколько будет)\b[,:—\s]*/)
    var expr = String(line[(prefix?.range.upperBound ?? line.startIndex)...])
    guard
      prefix != nil || expr.first?.isNumber == true || expr.hasPrefix("(") || expr.hasPrefix("-")
        || expr.firstMatch(of: /(?:плюс|минус|умнож|делить)/) != nil
    else { return nil }
    let invalid = Command.clarify("Укажите числа, скобки и операции +, −, × или ÷.")
    guard expr.count <= 256 else { return prefix != nil ? invalid : nil }
    let words = [
      "ноль", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять",
    ]
    expr = expr.replacing(/\b(?:ноль|один|два|три|четыре|пять|шесть|семь|восемь|девять|десять)\b/) {
      m in
      String(words.firstIndex(of: String(m.output))!)
    }.replacing(/умножить на|умножь на|[×хx]/, with: "*")
      .replacing(/разделить на|делить на|÷/, with: "/")
      .replacing("плюс", with: "+").replacing(/минус|−/, with: "-").replacing(",", with: ".")
      .trimmingCharacters(in: .whitespaces)
    guard expr.wholeMatch(of: /[0-9+*\/(). \-]+/) != nil else {
      return prefix != nil ? invalid : nil
    }
    guard prefix != nil || expr.contains(where: { "+-*/".contains($0) }) else { return nil }
    var parser = Expression(chars: Array(expr))
    do {
      let n = try parser.run()
      return .answer(
        String(format: "%.12g", n == 0 ? 0 : n).replacingOccurrences(of: ".", with: ","))
    } catch Expression.Issue.divisionByZero {
      return .clarify("На ноль делить нельзя.")
    } catch Expression.Issue.overflow { return .clarify("Слишком большие числа.") } catch {
      return invalid
    }
  }
}
