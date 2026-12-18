import SwiftUI // Подключаем SwiftUI для создания интерфейса приложения

struct ContentView: View { // Создаем главный экран калькулятора
    @AppStorage("calculator.expression") private var expression = "" // Сохраняем текущее выражение
    @AppStorage("calculator.history") private var historyData = Data() // сохраняем истоию в виде Data
    @AppStorage("calculator.memory") private var memory = 0.0 // Храним значение памяти калькулятора
    @AppStorage("calculator.lastResult") private var lastResult = "" // Храним последний результат вычисления
    @AppStorage("calculator.error") private var errorMessage = "" // Храним сообщение об ошибке
    @State private var showingHistory = false // Определяет открыто ли окно истории

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4) // Создаем массив колонок для сетки кнопок растояние между колонками 10 всего колонок 4
    private let rows: [[String]] = [ // Создаем массив строк с названиями кнопок
        ["MC", "MR", "M+", "M−"],
        ["C", "⌫", "(", ")"],
        ["7", "8", "9", "÷"],
        ["4", "5", "6", "×"],
        ["1", "2", "3", "−"],
        ["±", "0", ".", "+"],
        ["%", "История", "="]
    ]

    private var history: [Calculation] {
        (try? JSONDecoder().decode([Calculation].self, from: historyData)) ?? []
    } // Преобразуем Data обратно в массив Calculation

    var body: some View { // Описываем внешний вид главного экрана
        VStack(spacing: 14) { // Располагаем элементы вертикально с расстоянием 14
            Spacer(minLength: 20) // Добавляем свободное пространство сверху
            VStack(alignment: .trailing, spacing: 8) {
                Text(expression.isEmpty ? "0" : expression) // Показываем выражение или 0, если оно пустое
                    .font(.system(size: 32, weight: .medium, design: .rounded)) // настраиваем текст
                    .lineLimit(2).minimumScaleFactor(0.5) // Ограничиваем выражение двумя строками и если слишком длинный то разрешаем уменшать на 50%
                    .frame(maxWidth: .infinity, alignment: .trailing) // Растягиваем текст и выравниваем вправо
                    .accessibilityIdentifier("expressionDisplay") // индификатор для тестов но тесты я не делал
                if !lastResult.isEmpty { // Если есть последний результат
                    Text("=  \(lastResult)").font(.title3).foregroundStyle(.secondary) // Показываем результат после знака =
                }
                if !errorMessage.isEmpty { // Если есть сообщение об ошибке
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                        .accessibilityIdentifier("errorMessage") // показываем ошибку
                }
                Text("Память: \(format(memory))") // Показываем текущее значение памяти
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding().frame(maxWidth: .infinity, minHeight: 130)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))

            LazyVGrid(columns: columns, spacing: 10) { // Создаем сетку кнопок с 4 колонками
                ForEach(Array(rows.joined().enumerated()), id: \.offset) { _, title in // Объединяем все строки кнопок и перебираем каждую кнопку
                    Button { handle(title) } label: { // Создаем кнопку
                        Text(title).font(.title2.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .foregroundStyle(buttonForeground(title))
                            .background(buttonColor(title), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("key_\(title)")
                }
            }
            Spacer(minLength: 4)
        }
        .padding()
        .sheet(isPresented: $showingHistory) { historySheet } // Показываем историю в отдельном модальном окне
    }

    private var historySheet: some View { // Создаем экран истории
        NavigationStack { // Добавляем навигационный контейнер
            List(history) { item in // Выводим все элементы истории в список
                Button { // Каждая запись истории является кнопкой
                    expression = item.expression
                    lastResult = item.result
                    errorMessage = ""
                    showingHistory = false
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.expression).foregroundStyle(.primary)
                        Text("= \(item.result)").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("История (до 10)")
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("Готово") { showingHistory = false }
            } }
            .overlay {
                if history.isEmpty { ContentUnavailableView("История пуста", systemImage: "clock") }
            }
        }
    }

    private func handle(_ key: String) { // Обрабатываем нажатие любой кнопки
        switch key { // Проверяем, какая кнопка была нажата
        case "=": calculate()
        case "История": showingHistory = true
        case "C": expression = ""; lastResult = ""; errorMessage = ""
        case "⌫": if !expression.isEmpty { expression.removeLast() }; errorMessage = ""
        case "MC": memory = 0; errorMessage = ""
        case "MR": appendMemory()
        case "M+": changeMemory(by: 1)
        case "M−": changeMemory(by: -1)
        case "±": toggleSign()
        default: append(key)
        }
    }

    private func append(_ key: String) { // Добавляет нажатый символ в выражение
        errorMessage = "" // Убираем старую ошибку
        let operators = "+−×÷" // Список операторов
            if operators.contains(key) { // Проверяем является ли символ оператором
                if expression.isEmpty { // Проверяем пустое ли выражение
                    if key == "−" { expression = key } // В начале разрешаем только минус
                    return
                }
                if let last = expression.last, operators.contains(String(last)) { // Проверяем последний символ
                    expression.removeLast() // Удаляем предыдущий оператор
                }
                expression += key // Добавляем новый оператор
                return
            }
        if key == "." { // Если пользователь нажал десятичную точку
            let currentNumber = expression.split(whereSeparator: {
                "+−×÷()".contains($0) }).last.map(String.init) ?? "" // Разделяем выражение по операторам .last берем последнее число и преобразуем его в String или используем пустую строку
            guard !currentNumber.contains(".") else { errorMessage = "В числе уже есть десятичная точка"; return } // Проверяем, нет ли уже точки в текущем числе
            if currentNumber.isEmpty { expression += "0" }
        }
        expression += key
    }

    private func calculate() { // Выполняет вычисление выражениям
        do {
            let value = try ExpressionEvaluator.evaluate(expression) // Передаём выражение математическому вычислителю
            guard value.isFinite else { throw CalculatorError.invalidExpression }
            let result = format(value)
            lastResult = result // сохраняем
            errorMessage = ""
            var items = history // Добавляем новую запись в историю
            items.insert(Calculation(expression: expression, result:  result), at: 0) // // Добавляем новую запись в историю и добавляем ее в начала массива
            historyData = (try? JSONEncoder().encode(Array(items.prefix(10)))) ?? Data() // Преобразуем историю в JSON и сохраняем максимум 10 записей
        } catch let error as CalculatorError {
            errorMessage = error.message
        } catch {
            errorMessage = "Не удалось вычислить выражение"
        }
    }

    private func appendMemory() { // Вставляет значение памяти в выражение
        let value = memory // Получаем значение памяти
        let text = format(value) // Преобразуем его в строку
        if !expression.isEmpty, expression.last?.isNumber == true || expression.last == "." { expression += "×" } // Если выражение заканчивается числом или точкой то добавляем умножение
        expression += text // Добавляем значение памяти
        errorMessage = ""
    }

    private func changeMemory(by direction: Double) { // Изменяет значение памяти
        do { memory += direction * (try currentValue()) ; errorMessage = "" } // Прибавляем или вычитаем текущее значение
        catch let error as CalculatorError { errorMessage = error.message }
        catch { errorMessage = "Сначала введите число или выражение" }
    }

    private func currentValue() throws -> Double { // Получает текущее значение для операций памяти
        if !expression.isEmpty { return try ExpressionEvaluator.evaluate(expression) } // Если есть введенное выражение вычисляем его и выводим результат
        guard let value = Double(lastResult) else { throw CalculatorError.emptyExpression }
        return value
    }

    private func toggleSign() { // Меняет знак последнего числа
        errorMessage = "" // Очищаем ошибку
        guard !expression.isEmpty else { expression = "−"; return } // если выражения нет то просто ставим -
        let chars = Array(expression) // Преобразуем выражение в массив символов
        var start = chars.count // Начинаем поиск числа с конца строки
        while start > 0 && (chars[start - 1].isNumber || chars[start - 1] == ".") {
            start -= 1
        } // Двигаемся влево
        guard start < chars.count else {
            expression = "−(" + expression + ")"
            return
        } // Меняем знак всего выражения через скобки
        if start >= 2 && chars[start - 1] == "−" && chars[start - 2] == "(" {
            let before = String(chars[..<(start - 2)]) // Берём всё до скобки
            let number = String(chars[start..<chars.count]) // Берём последнее число
            expression = before + number
            return
        } // Если уже стоит (−число) убираем минус и скобки
        if start > 0 {
            let previous = chars[start - 1] // Берем символ перед числом
            if "+−×÷".contains(previous) {
                let before = String(chars[..<start]) // Берём всё до числа
                let number = String(chars[start..<chars.count]) // Берём последнее число
                expression = before + "(−" + number + ")"
                return
            }
        } // Если перед числом стоит оператор добавляем (−число)
        expression = "−" + String(chars[start..<chars.count]) // Если число первое, просто ставим перед ним минус
    }

    private func format(_ value: Double) -> String {
        if abs(value) < 1e-12 { return "0" }
        if value.rounded() == value && abs(value) < 1e15 { return String(Int64(value)) }
        return String(format: "%.10g", value)
    }

    private func buttonColor(_ key: String) -> Color {
        if key == "=" { return .orange }
        if ["÷", "×", "−", "+", "%", "(", ")"].contains(key) { return .orange.opacity(0.22) }
        if ["C", "⌫", "MC", "MR", "M+", "M−", "±", "История"].contains(key) { return .gray.opacity(0.2) }
        return .gray.opacity(0.12)
    }

    private func buttonForeground(_ key: String) -> Color { key == "=" ? .white : .primary }
}

#Preview { ContentView() }
