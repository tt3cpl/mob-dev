import Foundation // Подключаем Foundation для айди и Codable

struct Calculation: Identifiable, Codable { // создаем модель одного вычисления. Identifiable нужен SwiftUI Codable - для сохранения
    var id = UUID() // Уникальный идентификатор записи
    let expression: String // Хранит математическое выражение типа 25x4
    let result: String // Хранит результат вычисления
}
