import Foundation

/// Local, read-only commands. Never execute text produced by a translation or model.
enum LocalCalculations {
  static func parse(_ s: String) -> Command? {
    guard s.utf8.count <= 512, s.utf8.contains(where: { (48...57).contains($0) }) else {
      return nil
    }
    let text = s.replacingOccurrences(of: "ё", with: "е")
      .replacing(/[\p{Zs}]+/, with: " ")
      .replacing(/° *с\b/, with: "°c")
      .replacing(/^(?:посчитай|рассчитай|сколько будет)[ ]/, with: "")
    if let m = text.wholeMatch(
      of: /сколько процентов (?:составляет )?([0-9][0-9 .,]{0,16}) (?:от|из) ([0-9][0-9 .,]{0,16})/),
      let part = number(m.1), let base = number(m.2)
    {
      guard base > 0 else { return .clarify("На ноль делить нельзя.") }
      return .answer(format(part * 100 / base) + "%")
    }
    if let m = text.wholeMatch(
      of:
        /(?:(скидка|чаевые|сколько) )?([0-9]{1,6}(?:[.,][0-9]{1,4})?) *(?:%|процент(?:а|ов)?) (?:от|из|на) ([0-9][0-9 .,]{0,16}?)(?: *(?:рублей|рубля|рубль|руб|₽))?/
    ),
      let rate = number(m.2), let base = number(m.3)
    {
      let fraction = rate * base / 100
      guard m.1 == "скидка" || m.1 == "чаевые" else { return .answer(format(fraction)) }
      guard base == round(base, 2) else { return invalidMoney }
      let amount = round(fraction, 2)
      if m.1 == "чаевые" {
        return .answer("Чаевые \(format(amount)) ₽. Всего \(format(base + amount)) ₽.")
      }
      guard rate <= 100 else { return .clarify("Укажите скидку от 0 до 100%.") }
      return .answer("К оплате \(format(base - amount)) ₽. Экономия \(format(amount)) ₽.")
    }
    if let m = text.wholeMatch(
      of:
        /(?:раздели|подели) счет ([0-9][0-9 .,]{0,16}?)(?: *(?:рублей|рубля|рубль|руб|₽))? на ([0-9]{1,5}|двоих|троих|четверых|пятерых|шестерых)(?: человек(?:а)?)?/
    ),
      let base = number(m.1)
    {
      let people =
        Int(m.2) ?? ["двоих": 2, "троих": 3, "четверых": 4, "пятерых": 5, "шестерых": 6][m.2] ?? 0
      guard people > 0 else { return .clarify("Сколько человек делят счёт?") }
      guard base == round(base, 2) else { return invalidMoney }
      let cents = NSDecimalNumber(decimal: base * 100).intValue
      let (each, extra) = cents.quotientAndRemainder(dividingBy: people)
      let rest = extra == 0 ? "" : " Остаток \(format(Decimal(extra) / 100)) ₽."
      return .answer("По \(format(Decimal(each) / 100)) ₽ с человека." + rest)
    }
    guard
      let m = text.wholeMatch(
        of:
          /(?:переведи |пересчитай )?(минус |−|-)?([0-9][0-9 ,.]{0,16}?) *(?:(?:градус(?:а|ов)? (?:по )?)|° *)?([а-яcf]+) в (?:(?:градус(?:ы|ах)? (?:по )?)|° *)?([а-яcf]+)/
      ),
      let value = number(m.2), let from = scales[m.3]
    else { return nil }
    if text.hasPrefix("переведи "), scales[m.4] == nil { return nil }
    guard let to = scales[m.4], to.kind == from.kind else {
      return .clarify("Назовите совместимые единицы измерения.")
    }
    let x = m.1 == nil ? value : -value
    if from.kind == .temperature {
      let celsius = from.label == "°F" ? (x - 32) * 5 / 9 : x
      guard celsius >= Decimal(-27315) / 100 else {
        return .clarify("Температура ниже абсолютного нуля.")
      }
      let result = to.label == "°F" ? celsius * 9 / 5 + 32 : celsius
      return .answer("\(format(result)) \(to.label)")
    }
    guard !text.contains("градус"), !text.contains("°") else { return nil }
    return .answer("\(format(x * from.factor / to.factor)) \(to.label)")
  }

  private static let invalidMoney = Command.clarify(
    "Укажите рубли и не более двух знаков для копеек.")

  private static func number(_ digits: Substring) -> Decimal? {
    guard
      digits.wholeMatch(of: /(?:[0-9]{1,12}|[0-9]{1,3}(?: [0-9]{3}){1,3})(?:[.,][0-9]{1,4})?/)
        != nil
    else { return nil }
    return Decimal(
      string: digits.replacingOccurrences(of: " ", with: "").replacingOccurrences(
        of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
  }

  private static func round(_ value: Decimal, _ places: Int) -> Decimal {
    var source = value
    var rounded = Decimal()
    NSDecimalRound(&rounded, &source, places, .plain)
    return rounded
  }

  private static func format(_ value: Decimal) -> String {
    NSDecimalNumber(decimal: round(value, 12)).stringValue
      .replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "-", with: "−")
  }

  private enum Kind { case length, mass, time, volume, temperature }
  private struct Scale {
    let kind: Kind
    let label: String
    let factor: Decimal
  }
  private static let scales: [Substring: Scale] = {
    var result: [Substring: Scale] = [:]
    func add(_ kind: Kind, _ label: String, _ factor: Decimal, _ aliases: String) {
      for name in aliases.split(separator: " ") {
        result[name] = Scale(kind: kind, label: label, factor: factor)
      }
    }
    add(.length, "мм", 1, "мм миллиметр миллиметра миллиметров миллиметры миллиметрах")
    add(.length, "см", 10, "см сантиметр сантиметра сантиметров сантиметры сантиметрах")
    add(.length, "м", 1000, "м метр метра метров метры метрах")
    add(.length, "км", 1_000_000, "км километр километра километров километры километрах")
    add(.length, "дюйм", 254 / 10, "дюйм дюйма дюймов дюймы дюймах")
    add(.length, "фут", 3048 / 10, "фут фута футов футы футах")
    add(.length, "миля", 1_609_344, "миля мили миль милях")
    add(.mass, "мг", 1, "мг миллиграмм миллиграмма миллиграммов миллиграммы миллиграммах")
    add(.mass, "г", 1000, "г гр грамм грамма граммов граммы граммах")
    add(.mass, "кг", 1_000_000, "кг килограмм килограмма килограммов килограммы килограммах")
    add(.mass, "т", 1_000_000_000, "т тонна тонны тонн тоннах")
    add(.time, "с", 1, "с сек секунда секунды секунд секундах")
    add(.time, "мин", 60, "мин минута минуты минут минутах")
    add(.time, "ч", 3600, "ч час часа часов часы часах")
    add(.time, "дн.", 86400, "день дня дней дни днях сутки суток сутках")
    add(.time, "нед.", 604800, "неделя недели недель неделях")
    add(.volume, "мл", 1, "мл миллилитр миллилитра миллилитров миллилитры миллилитрах")
    add(.volume, "л", 1000, "л литр литра литров литры литрах")
    add(.temperature, "°C", 1, "c цельсий цельсия цельсию цельсиях")
    add(.temperature, "°F", 1, "f ф фаренгейт фаренгейта фаренгейту фаренгейты фаренгейтах")
    return result
  }()
}
