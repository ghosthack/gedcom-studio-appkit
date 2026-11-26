/// Day arithmetic for the calendars a GEDCOM date can be written in. Days
/// are `java.time` epoch days (0 = 1 JAN 1970 Gregorian), years are
/// astronomical (1 B.C. = 0, 2 B.C. = -1), and months use GEDCOM's numbering
/// for each calendar: Hebrew from TSH (1) to ELL (13), French Republican from
/// VEND (1) to COMP (13). The arithmetic is lenient: day 31 of a 30-day
/// month is simply the first of the next.
enum CalendarMath {
    /// Julian Day Number of 1 JAN 1970 Gregorian, epoch day 0.
    private static let JDN_EPOCH = 2440588

    static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    static func floorMod(_ a: Int, _ b: Int) -> Int { a - floorDiv(a, b) * b }

    // ---- Gregorian and Julian ---------------------------------------------------

    /// The year counted from 4801 B.C. and starting in March, so the leap day
    /// is the last day of the year (the usual JDN formula, with floored division).
    static func gregorianToEpochDay(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = marchYear(year, month)
        return day + marchDays(month) + 365 * y + floorDiv(y, 4) - floorDiv(y, 100) + floorDiv(y, 400) - 32045 - JDN_EPOCH
    }

    static func julianToEpochDay(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = marchYear(year, month)
        return day + marchDays(month) + 365 * y + floorDiv(y, 4) - 32083 - JDN_EPOCH
    }

    private static func marchYear(_ year: Int, _ month: Int) -> Int { year + 4800 - (month <= 2 ? 1 : 0) }

    /// Days in the months before `month`, counting from March.
    private static func marchDays(_ month: Int) -> Int {
        let m = month + (month <= 2 ? 9 : -3)
        return (153 * m + 2) / 5
    }

    static func gregorianLeap(_ year: Int) -> Bool {
        floorMod(year, 4) == 0 && (floorMod(year, 100) != 0 || floorMod(year, 400) == 0)
    }

    static func julianLeap(_ year: Int) -> Bool { floorMod(year, 4) == 0 }

    static func monthLength(_ month: Int, _ leap: Bool) -> Int {
        switch month {
        case 2: return leap ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    // ---- Hebrew -----------------------------------------------------------------
    // After Reingold & Dershowitz, "Calendrical Calculations": a year starts at
    // the molad of Tishri, postponed by the dehiyyot so that Rosh Hashanah never
    // falls on Sunday, Wednesday or Friday and years keep a legal length.

    /// 1 TSH 1 AM (7 OCT 3761 B.C. Julian) as an epoch day.
    private static let HEBREW_EPOCH = -1373427 - 719163

    static func hebrewLeap(_ year: Int) -> Bool { floorMod(7 * year + 1, 19) < 7 }

    /// Days from the epoch to the molad of Tishri of `year`, with the
    /// "not on Sunday, Wednesday or Friday" postponement.
    private static func elapsedDays(_ year: Int) -> Int {
        let months = floorDiv(235 * year - 234, 19)
        let parts = 12084 + 13753 * months
        let days = 29 * months + floorDiv(parts, 25920)
        return floorMod(3 * (days + 1), 7) < 3 ? days + 1 : days
    }

    /// Extra postponement that keeps this year and the last at legal lengths.
    private static func yearLengthCorrection(_ year: Int) -> Int {
        let ny0 = elapsedDays(year - 1), ny1 = elapsedDays(year), ny2 = elapsedDays(year + 1)
        if ny2 - ny1 == 356 { return 2 }
        if ny1 - ny0 == 382 { return 1 }
        return 0
    }

    static func hebrewNewYear(_ year: Int) -> Int { HEBREW_EPOCH + elapsedDays(year) + yearLengthCorrection(year) }

    static func hebrewYearLength(_ year: Int) -> Int { hebrewNewYear(year + 1) - hebrewNewYear(year) }

    /// Days in a Hebrew month; 0 for ADS (Adar II) in a common year.
    /// Cheshvan is long in "complete" years (355 or 385 days), Kislev short in
    /// "deficient" ones (353 or 383); Adar (Adar I in leap years) has 30 days
    /// only in leap years.
    static func hebrewMonthLength(_ year: Int, _ month: Int) -> Int {
        let length = hebrewYearLength(year)
        switch month {
        case 2: return length % 10 == 5 ? 30 : 29
        case 3: return length % 10 == 3 ? 29 : 30
        case 6: return hebrewLeap(year) ? 30 : 29
        case 7: return hebrewLeap(year) ? 29 : 0
        case 4, 9, 11, 13: return 29
        default: return 30
        }
    }

    static func hebrewToEpochDay(_ year: Int, _ month: Int, _ day: Int) -> Int {
        var month = month
        if month == 7 && !hebrewLeap(year) { month = 6 }
        var days = hebrewNewYear(year)
        var m = 1
        while m < month {
            days += hebrewMonthLength(year, m)
            m += 1
        }
        return days + day - 1
    }

    // ---- French Republican ------------------------------------------------------
    // Twelve months of 30 days and 5 or 6 complementary days. Years III, VII
    // and XI were sextile (leap), as decreed while the calendar was in use; the
    // same four-year rule is carried on before and after.

    /// 1 VEND I (22 SEP 1792) is `FRENCH_OFFSET + 365 + 1` as a Julian Day Number.
    private static let FRENCH_OFFSET = 2375474

    static func frenchToEpochDay(_ year: Int, _ month: Int, _ day: Int) -> Int {
        floorDiv(year * 1461, 4) + (month - 1) * 30 + day + FRENCH_OFFSET - JDN_EPOCH
    }

    static func frenchSextile(_ year: Int) -> Bool { floorDiv((year + 1) * 1461, 4) - floorDiv(year * 1461, 4) == 366 }

    static func frenchMonthLength(_ year: Int, _ month: Int) -> Int { month < 13 ? 30 : frenchSextile(year) ? 6 : 5 }

    // ---- java.time.LocalDate ----------------------------------------------------

    /// `LocalDate.ofEpochDay(day)`: proleptic Gregorian (year, month, day),
    /// with a year 0.
    static func civil(_ epochDay: Int) -> (year: Int, month: Int, day: Int) {
        // Howard Hinnant's days_from_civil inverse
        let z = epochDay + 719468
        let era = floorDiv(z, 146097)
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }
}
