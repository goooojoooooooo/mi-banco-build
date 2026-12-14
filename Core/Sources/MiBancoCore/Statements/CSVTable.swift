import Foundation

/// Error claro al superar los topes defensivos de una tabla CSV (SEC-11).
/// Tipo separado de `StatementError` para no romper `switch` exhaustivos en vistas existentes.
public enum CSVLimitError: Error, Equatable, Sendable {
    case tooManyRows(limit: Int)
    case tooManyColumns(limit: Int)
    case cellTooLong(limit: Int)
}

/// Mensaje claro en español para el usuario cuando un extracto CSV supera los topes defensivos (`SEC-11`).
public func csvLimitErrorMessage(_ error: CSVLimitError) -> String {
    switch error {
    case .tooManyRows:
        return "Este archivo tiene demasiadas filas para importarlo de una vez."
    case .tooManyColumns:
        return "Este archivo tiene demasiadas columnas. Usa el CSV que exporta tu banco."
    case .cellTooLong:
        return "Este archivo tiene campos demasiado largos. Usa el CSV que exporta tu banco."
    }
}

/// Una tabla CSV leída tal cual: cabeceras y filas de texto. Las columnas se buscan por nombre (con alias), nunca por
/// posición, y las desconocidas se ignoran: ningún formato de banco está confirmado con un fichero real.
public struct CSVTable: Equatable, Sendable {
    public static let maxRows = 50_000
    public static let maxColumns = 64
    public static let maxCellLength = 4_096

    public let headers: [String]
    /// Solo las filas con tantas celdas como la cabecera: una fila con más o menos nunca se lee por posición desplazada.
    public let rows: [[String]]
    /// Cuántas filas se descartaron por no tener el mismo número de celdas que la cabecera (quien lee el fichero las suma
    /// a las filas ignoradas).
    public let malformedRows: Int

    public init(headers: [String], rows: [[String]], malformedRows: Int = 0) {
        self.headers = headers
        self.rows = rows
        self.malformedRows = malformedRows
    }

    /// Celda recortada de la columna, o "" si no hay columna o la fila es más corta.
    func cell(_ row: [String], _ column: Int?) -> String { row.cell(column) }

    /// UTF-8 (sin BOM) o, si no lo es, Windows-1252; UTF-16 con BOM también. El separador es el más frecuente de la
    /// cabecera (`,`, `;` o tabulador) fuera de comillas. Comillas RFC 4180 (`""`), `\r\n` o `\n`, líneas en blanco fuera.
    /// Sin cabecera -> `.empty`.
    public static func parse(_ data: Data) throws -> CSVTable {
        guard let text = decodeCSVText(data) else { throw StatementError.unreadable }
        let scalars = Array(text.unicodeScalars)
        let delimiter = detectDelimiter(scalars)
        let records = try splitRecords(
            scalars,
            delimiter: delimiter,
            maxRows: maxRows,
            maxColumns: maxColumns,
            maxCellLength: maxCellLength
        )
        return try alignRecords(records)
    }

    /// Busca la cabecera real saltándose hasta 15 líneas iniciales de metadatos (extractos de CaixaBank / imagin / Trade Republic).
    public static func parseSkippingPreamble(_ data: Data, matching: ([String]) -> Bool) throws -> CSVTable? {
        guard let text = decodeCSVText(data) else { throw StatementError.unreadable }
        let scalars = Array(text.unicodeScalars)
        var lineStarts: [Int] = []
        var i = 0
        while i < scalars.count, lineStarts.count < 15 {
            while i < scalars.count, scalars[i] == "\r" || scalars[i] == "\n" { i += 1 }
            guard i < scalars.count else { break }
            lineStarts.append(i)
            while i < scalars.count, scalars[i] != "\r" && scalars[i] != "\n" { i += 1 }
        }
        for start in lineStarts.dropFirst() {
            let lineEnd = scalars[start...].firstIndex(where: { $0 == "\r" || $0 == "\n" }) ?? scalars.count
            let headerSlice = Array(scalars[start..<lineEnd])
            let delimiter = detectDelimiter(headerSlice)
            guard let headerRecord = try? splitRecords(
                headerSlice,
                delimiter: delimiter,
                maxRows: 1,
                maxColumns: maxColumns,
                maxCellLength: maxCellLength
            ).first else { continue }
            let names = headerRecord.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard matching(names) else { continue }
            let records = try splitRecords(
                Array(scalars[start...]),
                delimiter: delimiter,
                maxRows: maxRows,
                maxColumns: maxColumns,
                maxCellLength: maxCellLength
            )
            return try alignRecords(records)
        }
        return nil
    }

    private static func alignRecords(_ records: [[String]]) throws -> CSVTable {
        guard let header = records.first else { throw StatementError.empty }
        let body = records.dropFirst()
        let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var aligned: [[String]] = []
        for row in body {
            if row.count == names.count {
                aligned.append(row)
            } else if row.count > names.count, row[names.count...].allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                // Algunos bancos terminan cada línea de datos con un `;` que la cabecera no lleva: celdas sobrantes vacías.
                aligned.append(Array(row[..<names.count]))
            } else if row.count < names.count, names[row.count...].allSatisfy({ $0.isEmpty }) {
                // La cabecera termina con un separador de más (columnas sin nombre) y la fila no.
                aligned.append(row + Array(repeating: "", count: names.count - row.count))
            }
            // Cualquier otra diferencia: se descarta y se cuenta (nunca se lee por posición desplazada).
        }
        return CSVTable(headers: names, rows: aligned, malformedRows: body.count - aligned.count)
    }

    /// Índice de la primera columna cuyo nombre normalizado coincide con algún alias (se prueban en orden).
    public func column(_ aliases: [String]) -> Int? {
        let names = headers.map(normalizeHeader)
        for alias in aliases {
            let wanted = normalizeHeader(alias)
            if let i = names.firstIndex(of: wanted) { return i }
        }
        return nil
    }
}

/// Minúsculas, sin tildes, recortado, espacios interiores colapsados y `_` como espacio.
public func normalizeHeader(_ s: String) -> String {
    let cleaned = s.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "_", with: " ")
    let folded = cleaned.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    return folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// Importe con signo en formato europeo o con punto ("-23,45", "1.250,00", "+5,00", "7", "12.50", "23,45-") -> céntimos.
public func parseSignedEuropeanAmount(_ raw: String) -> Int? {
    var s = raw.replacingOccurrences(of: "\u{2212}", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    var negative = false
    if s.hasPrefix("-") {
        negative = true
        s.removeFirst()
    } else if s.hasPrefix("+") {
        s.removeFirst()
    } else if s.hasSuffix("-") {
        negative = true
        s.removeLast()
    }
    guard let cents = parseAmountToCents(Substring(s)) else { return nil }
    return negative ? -cents : cents
}

/// Importe de un extracto con punto decimal (Revolut, Trade Republic); si trae coma se lee como europeo.
func parseStatementDecimal(_ raw: String) -> Int? {
    let s = raw.replacingOccurrences(of: "\u{2212}", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    if s.contains(",") { return parseSignedEuropeanAmount(s) }
    return centsFromDecimalString(s)
}

private extension Array where Element == String {
    /// Celda recortada de la columna, o "" si no hay columna o la fila es más corta.
    func cell(_ column: Int?) -> String {
        guard let column, column < count else { return "" }
        return self[column].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: Decodificación

private let windows1252High: [UInt32] = [
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
]

private func decodeCSVText(_ data: Data) -> String? {
    let bytes = [UInt8](data)
    if bytes.starts(with: [0xFF, 0xFE]) { return String(data: Data(bytes.dropFirst(2)), encoding: .utf16LittleEndian) }
    if bytes.starts(with: [0xFE, 0xFF]) { return String(data: Data(bytes.dropFirst(2)), encoding: .utf16BigEndian) }
    let body = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? Array(bytes.dropFirst(3)) : bytes
    if let utf8 = String(data: Data(body), encoding: .utf8) { return utf8 }
    // Windows-1252 a mano: idéntico en Linux e iOS.
    var scalars = String.UnicodeScalarView()
    for b in body {
        let value: UInt32 = (b >= 0x80 && b <= 0x9F) ? windows1252High[Int(b) - 0x80] : UInt32(b)
        if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
    }
    return String(scalars)
}

private func detectDelimiter(_ scalars: [Unicode.Scalar]) -> Unicode.Scalar {
    var counts: [Unicode.Scalar: Int] = [",": 0, ";": 0, "\t": 0]
    var inQuotes = false
    for s in scalars {
        if s == "\"" { inQuotes.toggle(); continue }
        if inQuotes { continue }
        if s == "\n" || s == "\r" {
            // La primera línea no vacía es la cabecera.
            if counts.values.reduce(0, +) > 0 { break }
            continue
        }
        if counts[s] != nil { counts[s]! += 1 }
    }
    var best: Unicode.Scalar = ","
    for candidate in [",", ";", "\t"] as [Unicode.Scalar] where counts[candidate]! > counts[best]! { best = candidate }
    return best
}

private func splitRecords(
    _ scalars: [Unicode.Scalar],
    delimiter: Unicode.Scalar,
    maxRows: Int,
    maxColumns: Int,
    maxCellLength: Int
) throws -> [[String]] {
    var records: [[String]] = []
    var row: [String] = []
    var field = String.UnicodeScalarView()
    var fieldLength = 0
    var inQuotes = false
    var quoted = false
    var blankWasQuoted = false

    func appendScalar(_ scalar: Unicode.Scalar) throws {
        fieldLength += 1
        if fieldLength > maxCellLength {
            throw CSVLimitError.cellTooLong(limit: maxCellLength)
        }
        field.append(scalar)
    }

    func endField() throws {
        if row.count >= maxColumns {
            throw CSVLimitError.tooManyColumns(limit: maxColumns)
        }
        row.append(String(field))
        field = String.UnicodeScalarView()
        fieldLength = 0
        quoted = false
    }
    func endRecord() throws {
        try endField()
        // Línea en blanco: un solo campo vacío sin comillas.
        if !(row.count == 1 && row[0].isEmpty && !blankWasQuoted) {
            // La primera fila no vacía es la cabecera; a partir de ahí se admiten como mucho `maxRows` filas de datos.
            if records.count > maxRows {
                throw CSVLimitError.tooManyRows(limit: maxRows)
            }
            records.append(row)
        }
        row = []
        blankWasQuoted = false
    }
    var i = 0
    while i < scalars.count {
        let s = scalars[i]
        if inQuotes {
            if s == "\"" {
                if i + 1 < scalars.count, scalars[i + 1] == "\"" {
                    try appendScalar("\"")
                    i += 1
                } else {
                    inQuotes = false
                }
            } else {
                try appendScalar(s)
            }
        } else if s == "\"" && field.isEmpty && !quoted {
            inQuotes = true
            quoted = true
            blankWasQuoted = true
        } else if s == delimiter {
            try endField()
        } else if s == "\n" || s == "\r" {
            if s == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
            try endRecord()
        } else {
            try appendScalar(s)
        }
        i += 1
    }
    // Una comilla abierta que no se cierra: el fichero está cortado y lo que quedó dentro no es de fiar.
    if inQuotes { throw StatementError.unreadable }
    if !field.isEmpty || !row.isEmpty || quoted { try endRecord() }
    return records
}
