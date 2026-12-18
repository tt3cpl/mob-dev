import Foundation // Подключаем Foundation для работы с базовыми типами и числами
import SwiftUI

enum CalculatorError: Error {
    case emptyExpression, invalidExpression, divisionByZero
    var message: String { // Создаем перечисление ошибок калькулятора
        switch self {
        case .emptyExpression: return "Введите выражение"
        case .invalidExpression: return "Проверьте выражение и скобки"
        case .divisionByZero: return "На ноль делить нельзя"
        }
    }
}

struct ExpressionEvaluator { // Создаем структуру, которая разбирает и вычисляет выражения
    private enum Token: Equatable { case number(Double), plus, minus, multiply, divide, leftParen, rightParen, percent } // Создаем токены для операций
    private var tokens: [Token] = []
    private var position = 0

    static func evaluate(_ source: String) throws -> Double { // Главная функция принимает строку и возвращает результат
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CalculatorError.emptyExpression } // Проверяем что строка не пустая
        var parser = ExpressionEvaluator() // Создаем новый экземпляр парсера
        try parser.tokenize(source) // Преобразуем строку в массив токенов
        let result = try parser.parseExpression() // Разбираем токены и вычисляем результат
        guard parser.position == parser.tokens.count else { throw CalculatorError.invalidExpression } // Проверяем что обработаны все токены
        return result // Возвращаем результат
}

    private mutating func tokenize(_ source: String) throws { // Разбивает строку на отдельные токены
        let chars = Array(source) // Преобразуем строку в массив символов
        var i = 0 // Индекс текущего символа
        while i < chars.count { // Пока не дошли до конца
            let c = chars[i] // Получаем текущий символ
            if c.isWhitespace { i += 1; continue } // Если это пробел
            switch c {
            case "+": tokens.append(.plus); i += 1
            case "−", "-": tokens.append(.minus); i += 1
            case "×", "*": tokens.append(.multiply); i += 1
            case "÷", "/": tokens.append(.divide); i += 1
            case "(": tokens.append(.leftParen); i += 1
            case ")": tokens.append(.rightParen); i += 1
            case "%": tokens.append(.percent); i += 1
            case ".", "0"..."9":
                let start = i; var dots = 0 // Запоминаем начало числа и считаем количество точек
                while i < chars.count && (chars[i].isNumber || chars[i] == ".") {
                    if chars[i] == "." { dots += 1 } // Если текущий символ  точка то прибавляем точки
                    i += 1
                }
                guard dots <= 1, let value = Double(String(chars[start..<i])) else { throw CalculatorError.invalidExpression } // Разрешаем максимум одну десятичную точку
                tokens.append(.number(value)) // / Добавляем полученное число в массив токенов
            default: throw CalculatorError.invalidExpression
            }
        }
    }

    private mutating func parseExpression() throws -> Double { // Обрабатывает сложение и вычитание
        var value = try parseTerm() // // Сначала вычисляем умножение/деление
        while position < tokens.count {
            if match(.plus) { value += try parseTerm() }
            else if match(.minus) { value -= try parseTerm() }
            else { break } // Если это не + и не - то прекращаем обработку
        }
        return value // Возвращаем результат сложения/вычитания
    }

    private mutating func parseTerm() throws -> Double { // // Обрабатывает умножение и деление
        var value = try parseUnary() // Сначала обрабатываем унарный плюс/минус и проценты
        while position < tokens.count {
            if match(.multiply) { value *= try parseUnary() }
            else if match(.divide) {
                let divisor = try parseUnary()
                guard divisor != 0 else { throw CalculatorError.divisionByZero } // Проверяем что делитель не равен нулю
                value /= divisor
            } else { break }
        }
        return value
    }

    private mutating func parseUnary() throws -> Double { // Обрабатывает унарный плюс, минус и процент
        if match(.plus) { return try parseUnary() }
        if match(.minus) { return -(try parseUnary()) } // Если перед числом стоит - то меняем знак на отрицательный
        var value = try parsePrimary()
        while match(.percent) { value /= 100 }
        return value
    }

    private mutating func parsePrimary() throws -> Double { // Обрабатывает числа и выражения в скобках
        guard position < tokens.count else { throw CalculatorError.invalidExpression }
        let token = tokens[position]; position += 1
        switch token {
        case .number(let value): return value
        case .leftParen: // Если встретили (
            let value = try parseExpression() // Вычисляем выражение внутри скобок
            guard match(.rightParen) else { throw  CalculatorError.invalidExpression } // Проверяем наличие закрывающей скобки
            return value
        default: throw CalculatorError.invalidExpression
        }
    }

    private mutating func match(_ token: Token) -> Bool {
        guard position < tokens.count, tokens[position] == token else { return false }
        position += 1
        return true
    }
}

#Preview { ContentView() }
