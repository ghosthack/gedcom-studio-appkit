import AppKit
import Testing
import GedcomJSON
@testable import GedcomStudioKit

/// Port of `ViewLogicTest`: the small decisions pages make: ages on the
/// timeline, list filtering, the people list's second line, and the charts'
/// trees and lines. (Approximate years, media thumbnails and the watcher's
/// back-off are in ModelTests and LogicTests.)
@MainActor
struct ViewLogicTests {
    static func person(_ key: String, _ name: String) -> Model.PersonSummary {
        Model.PersonSummary(key: key, name: name)
    }

    @Test func testTheLinkToHiddenFamilies() {
        XCTAssertEqual("Show 1 hidden family", PersonView.hiddenLabel(1))
        XCTAssertEqual("Show 3 hidden families", PersonView.hiddenLabel(3))
    }

    @Test func testAgesOnTheTimeline() {
        let death = Model.Event(tag: "DEAT", label: "Died", type: "", date: "1920", year: 1920, place: "", value: "")
        let birth = Model.Event(tag: "BIRT", label: "Born", type: "", date: "1850", year: 1850, place: "", value: "")
        let baptism = Model.Event(tag: "BAPM", label: "Baptised", type: "", date: "1850", year: 1850, place: "", value: "")
        XCTAssertEqual("aged 70", PersonView.TimelineRow.age(death, 1850))
        XCTAssertNil(PersonView.TimelineRow.age(birth, 1850))
        XCTAssertNil(PersonView.TimelineRow.age(baptism, 1850))
        XCTAssertNil(PersonView.TimelineRow.age(death, nil))
    }

    @Test func testBirthDeathAndBurialPlacesSaySo() {
        func ev(_ tag: String) -> Model.Event {
            Model.Event(tag: tag, label: tag, type: "", date: "", year: nil, place: "Quilmes", value: "")
        }
        XCTAssertEqual("Place of birth: Quilmes", PersonView.TimelineRow.place(ev("BIRT")))
        XCTAssertEqual("Place of death: Quilmes", PersonView.TimelineRow.place(ev("DEAT")))
        XCTAssertEqual("Place of burial: Quilmes", PersonView.TimelineRow.place(ev("BURI")))
        XCTAssertEqual("Quilmes", PersonView.TimelineRow.place(ev("RESI")))
    }

    @Test func testOwnFamiliesMostRecentFirst() {
        func fam(_ key: String, married: Int? = nil, childBorn: [String] = []) -> Model.OwnFamily {
            let m = married.map { Model.Event(tag: "MARR", label: "Married", type: "", date: "\($0)", year: $0, place: "", value: "") }
            return Model.OwnFamily(family: key, role: "husband", partner: nil, married: m, divorced: false, hidden: false,
                                   children: childBorn.map { Model.PersonSummary(key: "I" + $0, name: "", born: $0) })
        }
        let families = [
            fam("F1", married: 1870),
            fam("F2"),                                   // undated
            fam("F3", childBorn: ["ABT 1895", "1893"]),  // dated by the eldest child
            fam("F4", married: 1880),
            fam("F5"),                                   // undated
        ]
        XCTAssertEqual(["F3", "F4", "F1", "F5", "F2"], PersonView.newestFirst(families).map(\.family))
        XCTAssertEqual([], PersonView.newestFirst([]).map(\.family))
    }

    @Test func testFilterIsAccentAndCaseBlindAndWordByWord() {
        let items = RecordViews.recordItems([
            Model.RecordSummary("S1", "sources", "Registre paroissial de Génova", 2, nil, nil),
            Model.RecordSummary("S2", "sources", "Census 1881", 0, nil, nil),
        ])
        XCTAssertEqual(["S1"], RecordViews.filter(items, "genova regis").map { $0.key })
        XCTAssertEqual(["S2"], RecordViews.filter(items, "s2").map { $0.key })
        XCTAssertEqual(2, RecordViews.filter(items, " ").count)
        XCTAssertEqual("Used 2 times", items[0].detail)
        XCTAssertEqual("Not used", items[1].detail)
    }

    @Test func testPeopleListShowsWhatASearchMatched() {
        let p = Model.PersonSummary(key: "I1", name: "Maria Rossi", given: "Maria", surname: "Rossi", sex: "F", born: "1850",
                                    lifespan: "b. 1850", matched: "Mimi")
        XCTAssertEqual("b. 1850  ·  matches “Mimi”", PersonCellView.detail(p))
        XCTAssertEqual(" ", PersonCellView.detail(ViewLogicTests.person("I2", "X")))
    }

    @Test func testAncestorsChartHasEmptySlotsForMissingParents() {
        let ped = Model.Pedigree(ViewLogicTests.person("I1", "A"), Model.Pedigree(ViewLogicTests.person("I2", "B"), nil, nil), nil)
        let root = TreeChart.ancestors(ped, 2)
        XCTAssertEqual(2, root.next.count)
        XCTAssertTrue(root.next[0].kind == .person)
        XCTAssertTrue(root.next[1].kind == .empty)
        XCTAssertEqual("mother", root.next[1].relation)
        XCTAssertEqual("I1", root.next[1].owner)
        // the father's own parents are empty slots one generation further
        XCTAssertEqual(2, root.next[0].next.count)
        XCTAssertTrue(TreeChart.ancestors(ped, 0).next.isEmpty)
    }

    @Test func testConnectorsRunFromBoxToBox() {
        let a = CGRect(x: 0, y: 0, width: 100, height: 40)
        let b = CGRect(x: 150, y: 100, width: 100, height: 40)
        let h = TreeChart.connector(a, b).boundingBoxOfPath
        XCTAssertTrue(abs(h.minX - 100) < 0.01, "\(h)")
        XCTAssertTrue(abs(h.maxX - 150) < 0.01, "\(h)")
        let v = TreeChart.connectorDown(a, CGRect(x: 200, y: 100, width: 100, height: 40)).boundingBoxOfPath
        XCTAssertTrue(abs(v.minY - 40) < 0.01, "\(v)")
        XCTAssertTrue(abs(v.maxY - 100) < 0.01, "\(v)")
    }

    @Test func testEllipsize() {
        let font = NSFont.systemFont(ofSize: 12)
        XCTAssertEqual("Maria", TreeChart.ellipsize("Maria", font, 500))
        let cut = TreeChart.ellipsize("Maria Luisa Giovanna Rossi di Genova", font, 80)
        XCTAssertTrue(cut.hasSuffix("…") && TreeChart.textWidth(cut, font) <= 80, cut)
    }

    @Test func testFamilyBoxesShowTheMarriage() {
        let married = Model.Event(tag: "MARR", label: "Married", type: "", date: "ABT 1848", year: 1848, place: "Genova", value: "")
        XCTAssertEqual("m. c. 1848  ·  F1", TreeChart.familyLabel(Model.DescendantFamily("F1", ViewLogicTests.person("I4", "T"), married, false, [])))
        XCTAssertEqual("F6  ·  partner unknown", TreeChart.familyLabel(Model.DescendantFamily("F6", nil, nil, false, [])))
        XCTAssertEqual("m. 1875  ·  divorced  ·  F2", TreeChart.familyLabel(Model.DescendantFamily("F2", ViewLogicTests.person("I2", "M"),
            Model.Event(tag: "MARR", label: "Married", type: "", date: "1875", year: 1875, place: "", value: ""), true, [])))
    }

    @Test func testMediaItemsKeepTheirThumbnail() {
        XCTAssertEqual("/f", RecordViews.recordItems([Model.RecordSummary("M1", "media", "", 1, "/f", "image/png")]).first?.thumbnail)
    }
}

/// Port of `RelativeDialogsTest`.
@MainActor
struct RelativeDialogsTests {
    @Test func testNamesPutTheSurnameBetweenSlashes() {
        XCTAssertEqual("Maria Luisa /Rossi/", RelativeDialogs.gedcomName(" Maria Luisa ", "Rossi"))
        XCTAssertEqual("/Rossi/", RelativeDialogs.gedcomName("", "Rossi"))
        XCTAssertEqual("Maria //", RelativeDialogs.gedcomName("Maria", " "))
    }

    @Test func testLikelySex() {
        XCTAssertEqual("M", RelativeDialogs.likelySex("father", "F"))
        XCTAssertEqual("F", RelativeDialogs.likelySex("mother", "M"))
        XCTAssertEqual("M", RelativeDialogs.likelySex("spouse", "F"))
        XCTAssertEqual("U", RelativeDialogs.likelySex("spouse", "U"))
        XCTAssertEqual("U", RelativeDialogs.likelySex("child", "F"))
    }

    @Test func testAMothersChildTakesThePartnersSurname() throws {
        let p = Model.Person.from(try Json.parseObject(modelTestPerson))
        XCTAssertEqual("Bianchi", RelativeDialogs.likelySurname("child", p, "F2"))
        XCTAssertEqual("Rossi", RelativeDialogs.likelySurname("sibling", p, nil))
        XCTAssertEqual("", RelativeDialogs.likelySurname("spouse", p, nil))
    }

    @Test func testTheUnlinkQuestionSaysNobodyIsDeleted() throws {
        let p = Model.Person.from(try Json.parseObject(modelTestPerson))
        let father = p.relatives()[0]
        let q = RelativeDialogs.unlinkQuestion(p.summary, father)
        XCTAssertTrue(q.contains("Nobody is deleted"), q)
        XCTAssertTrue(q.contains("Giuseppe Rossi will no longer be linked as Maria Rossi’s father"), q)
    }

    @Test func testRelationsAreJavas() {
        XCTAssertEqual(["child", "spouse", "father", "mother", "sibling"], RelativeDialogs.relations.map { $0.code })
        XCTAssertEqual(["Child", "Partner", "Father", "Mother", "Sibling"], RelativeDialogs.relations.map { $0.label })
    }
}
