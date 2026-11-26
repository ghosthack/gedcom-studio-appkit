import Foundation
import Testing
@testable import GedcomStudioKit

/// Ports of `HistoryTest`, `EditSessionTest`, `EventKindsTest`, `PhotoMathTest`,
/// `ThemeTest` and the watcher's back-off from `ViewLogicTest`.
struct HistoryTests {
    @Test func testBackAndForward() {
        let h = History<String>()
        XCTAssertFalse(h.canGoBack)
        h.visit("a")
        h.visit("b")
        h.visit("c")
        XCTAssertEqual("b", h.back())
        XCTAssertEqual("a", h.back())
        XCTAssertNil(h.back())
        XCTAssertEqual("b", h.forward())
        XCTAssertTrue(h.canGoForward)
    }

    @Test func testGoingSomewhereNewDropsTheForwardList() {
        let h = History<String>()
        h.visit("a")
        h.visit("b")
        _ = h.back()
        h.visit("x")
        XCTAssertFalse(h.canGoForward)
        XCTAssertEqual("a", h.back())
    }

    @Test func testRevisitingTheCurrentPlaceAddsNothing() {
        let h = History<Place>()
        h.visit(.personPage("I1"))
        h.visit(.personPage("I1"))
        XCTAssertFalse(h.canGoBack)
        h.replace(.ancestors("I1", depth: 5))
        XCTAssertEqual(.ancestors("I1", depth: 5), h.current)
        XCTAssertFalse(h.canGoBack)
    }

    @Test func testKeepsTheLast200() {
        let h = History<Int>()
        for i in 0..<250 { h.visit(i) }
        var n = 0
        while h.back() != nil { n += 1 }
        XCTAssertEqual(199, n)
    }
}

struct EditSessionTests {
    @Test func testSendsOnlyChangedFieldsWithWhatTheFormShowed() {
        let s = EditSession(["birth.date": "1850", "occupation": "", "given": "Maria"])
        let r = s.request(["birth.date": "12 jun 1850", "occupation": "", "given": "Maria "])
        XCTAssertEqual(["birth.date": "12 jun 1850"], r.set)
        XCTAssertEqual(["birth.date": "1850"], r.seen)
    }

    @Test func testNothingChangedIsAnEmptyRequest() {
        let s = EditSession(["given": "Maria"])
        XCTAssertTrue(s.request(["given": "Maria"]).isEmpty)
    }

    @Test func testRebaseKeepsTheUsersChangesAndTakesTheirsElsewhere() {
        let s = EditSession(["occupation": "", "birth.date": "1850", "surname": "Rossi"])
        // the user changed the birth date; someone else set the occupation meanwhile
        let mine: OrderedStrings = ["occupation": "", "birth.date": "12 JUN 1850", "surname": "Rossi"]
        let latest: OrderedStrings = ["occupation": "Baker", "birth.date": "1850", "surname": "Rossi"]
        let r = s.rebase(mine, latest)
        XCTAssertEqual("Baker", r.values["occupation"])
        XCTAssertEqual("12 JUN 1850", r.values["birth.date"])
        XCTAssertEqual(Set(["occupation"]), Set(r.changedElsewhere))
        XCTAssertTrue(r.clashes.isEmpty)
        // the next save is checked against the latest values
        let again = s.request(r.values)
        XCTAssertEqual(["birth.date": "12 JUN 1850"], again.set)
        XCTAssertEqual(["birth.date": "1850"], again.seen)
    }

    @Test func testBothChangingOneFieldDifferentlyIsAClash() {
        let s = EditSession(["occupation": ""])
        let r = s.rebase(["occupation": "Cook"], ["occupation": "Baker"])
        XCTAssertEqual("Cook", r.values["occupation"])
        XCTAssertEqual(["occupation"], r.clashes)
    }

    @Test func testBothMakingTheSameChangeIsNoClash() {
        let s = EditSession(["occupation": ""])
        let r = s.rebase(["occupation": "Baker"], ["occupation": "Baker"])
        XCTAssertTrue(r.clashes.isEmpty)
        XCTAssertTrue(s.request(r.values).isEmpty)
    }

    @Test func testFindsTheFieldARefusalIsAbout() {
        let keys: Set<String> = ["birth.date", "death.date"]
        XCTAssertEqual("birth.date", EditSession.fieldOf("birth.date: 'sometime' is not a GEDCOM date; use …", keys))
        XCTAssertNil(EditSession.fieldOf("a family can't have two husbands", keys))
        XCTAssertNil(EditSession.fieldOf("other: no", keys))
        XCTAssertNil(EditSession.fieldOf(nil, keys))
    }
}

struct EventKindsTests {
    /// The labels core's `Event.label()` gives (EventKindsTest checks them against
    /// core directly; the Swift core is a separate target, so they are pinned here).
    static let coreLabels: [String: String] = [
        "BIRT": "Born", "CHR": "Christened", "BAPM": "Baptised", "DEAT": "Died", "BURI": "Buried", "CREM": "Cremated",
        "ADOP": "Adopted", "BARM": "Bar mitzvah", "BASM": "Bas mitzvah", "CONF": "Confirmed", "FCOM": "First communion",
        "ORDN": "Ordained", "NATU": "Naturalised", "EMIG": "Emigrated", "IMMI": "Immigrated", "CENS": "Census",
        "PROB": "Probate", "WILL": "Will", "GRAD": "Graduated", "RETI": "Retired", "RESI": "Residence", "OCCU": "Occupation",
        "EDUC": "Education", "RELI": "Religion", "TITL": "Title", "NATI": "Nationality", "DSCR": "Description",
        "PROP": "Property", "NCHI": "Children", "NMR": "Marriages", "MARR": "Married", "DIV": "Divorced", "ENGA": "Engaged",
        "MARB": "Banns", "MARC": "Marriage contract", "MARL": "Marriage licence", "MARS": "Marriage settlement",
        "ANUL": "Annulled", "DIVF": "Divorce filed", "EVEN": "Event", "FACT": "Fact",
    ]

    @Test func testTheMenusOfferEachTagOnceWithItsLabel() {
        for groups in [EventKinds.person, EventKinds.family] {
            var seen = Set<String>()
            for g in groups {
                for tag in g.tags {
                    XCTAssertEqual(EventKindsTests.coreLabels[tag], EventKinds.label(tag), tag)
                    XCTAssertTrue(seen.insert(tag).inserted, tag + " twice")
                }
            }
        }
        XCTAssertEqual(["OCCU", "EDUC", "RELI", "TITL", "NATI", "DSCR", "PROP", "NCHI", "NMR", "FACT"], EventKinds.attributes)
        XCTAssertEqual("Other event…", EventKinds.menuLabel("EVEN"))
        XCTAssertEqual("Number of children", EventKinds.valueHint("NCHI"))
        XCTAssertEqual("ZZZZ", EventKinds.label("ZZZZ"))
    }

    @Test func testChangesReadAsWords() {
        XCTAssertEqual("residence date", EventKinds.describeChange("RESI:1.date"))
        XCTAssertEqual("event added", EventKinds.describeChange("+EVEN.type"))
        XCTAssertEqual("died added", EventKinds.describeChange("+DEAT"))
        XCTAssertEqual("residence removed", EventKinds.describeChange("-RESI:2"))
        XCTAssertEqual("note", EventKinds.describeChange("NOTE:0"))
        XCTAssertEqual("note added", EventKinds.describeChange("+NOTE"))
        XCTAssertEqual("other name", EventKinds.describeChange("NAME:1.given"))
        XCTAssertEqual("nicknames", EventKinds.describeChange("nicknames"))
        XCTAssertEqual("TITL line", EventKinds.describeChange("0 TITL"))
        XCTAssertEqual("AUTH line removed", EventKinds.describeChange("-1 AUTH"))
    }
}

struct PhotoMathTests {
    @Test func testCropIsTheNamedRectangle() {
        XCTAssertEqual(IntRect(620, 120, 360, 420), PhotoMath.cropRect(1200, 800, Model.Crop(620, 120, 360, 420)))
    }

    @Test func testNoCropIsTheWholePicture() {
        XCTAssertEqual(IntRect(0, 0, 600, 800), PhotoMath.cropRect(600, 800, nil))
    }

    @Test func testZeroWidthOrHeightRunsToTheEdge() {
        XCTAssertEqual(IntRect(100, 50, 500, 750), PhotoMath.cropRect(600, 800, Model.Crop(100, 50, 0, 0)))
    }

    @Test func testCropIsKeptInsideThePicture() {
        XCTAssertEqual(IntRect(500, 700, 100, 100), PhotoMath.cropRect(600, 800, Model.Crop(500, 700, 400, 400)))
        XCTAssertEqual(IntRect(0, 0, 600, 800), PhotoMath.cropRect(600, 800, Model.Crop(900, 10, 10, 10)))
    }

    @Test func testCoverCentresAcrossAndFavoursTheTopOfPortraits() {
        // landscape into a square: centred across
        XCTAssertEqual(IntRect(200, 0, 800, 800), PhotoMath.cover(IntRect(0, 0, 1200, 800), 32, 32))
        // portrait into a square: a quarter of the spare height above
        XCTAssertEqual(IntRect(0, 50, 600, 600), PhotoMath.cover(IntRect(0, 0, 600, 800), 32, 32))
        // offsets carry through
        XCTAssertEqual(IntRect(620, 135, 360, 360), PhotoMath.cover(IntRect(620, 120, 360, 420), 10, 10))
    }

    @Test func testFitShrinksButNeverEnlarges() {
        XCTAssertEqual(IntSize(300, 400), PhotoMath.fit(600, 800, 1000, 400))
        XCTAssertEqual(IntSize(60, 80), PhotoMath.fit(60, 80, 1000, 1000))
    }

    @Test func testInitials() {
        XCTAssertEqual("MR", PhotoMath.initials("Maria", "Rossi", "Maria Rossi"))
        XCTAssertEqual("ÉP", PhotoMath.initials("élodie", "Pérez", ""))
        XCTAssertEqual("M", PhotoMath.initials("Maria", "", "Maria"))
        XCTAssertEqual("JD", PhotoMath.initials("", "", "John Doe"))
        XCTAssertEqual("?", PhotoMath.initials("", "", ""))
    }
}

struct ThemeTests {
    @Test func testMacDarkOnlyWhenTheKeySaysSo() {
        XCTAssertEqual(Theme.dark, Theme.parseMac(0, "Dark\n"))
        XCTAssertEqual(Theme.light, Theme.parseMac(1, "The domain/default pair does not exist"))
    }

    @Test func testWindowsAndGnome() {
        XCTAssertEqual(Theme.dark, Theme.parseWindows("    AppsUseLightTheme    REG_DWORD    0x0"))
        XCTAssertEqual(Theme.light, Theme.parseWindows("    AppsUseLightTheme    REG_DWORD    0x1"))
        XCTAssertNil(Theme.parseWindows("nothing"))
        XCTAssertEqual(Theme.dark, Theme.parseGnome("'prefer-dark'\n"))
        XCTAssertNil(Theme.parseGnome("'default'"))
    }

    @Test func testToggles() {
        XCTAssertEqual(Theme.dark, Theme.light.other)
        XCTAssertEqual(Theme.light, Theme.dark.other)
        XCTAssertEqual("DARK", Theme.dark.rawValue)  // as Java's prefs store it
    }
}

struct WatcherTests {
    @Test func testReconnectionWaitsLongerEachTimeUpToHalfAMinute() {
        XCTAssertEqual(1, ChangeWatcher.backoff(0))
        XCTAssertEqual(2, ChangeWatcher.backoff(1))
        XCTAssertEqual(30, ChangeWatcher.backoff(5))
        XCTAssertEqual(30, ChangeWatcher.backoff(50))
    }
}
