import Testing
import GedcomJSON
@testable import GedcomStudioKit

/// Port of `ModelTest`.
let modelTestPerson = """
{"key":"I1","name":"Maria Rossi","given":"Maria","surname":"Rossi","sex":"F","born":"1850","died":"ABT 1920",
 "deceased":true,"lifespan":"1850–ABT 1920","photo":"/api/v1/files/a/people/I1/photos/0?sig=x","suffix":"",
 "otherNames":[{"name":"Mary Ross","type":"aka"}],"nicknames":["Mimi"],
 "events":[{"tag":"BIRT","label":"Born","type":"","date":"12 JUN 1850","year":1850,"place":"Genova","value":""},
           {"tag":"OCCU","label":"Occupation","type":"","date":"","year":null,"place":"","value":"Sailor"}],
 "parents":[{"family":"F1","father":{"key":"I3","name":"Giuseppe Rossi"},"mother":null,
             "siblings":[{"key":"I5","name":"Paolo Rossi"}]}],
 "halfSiblings":[],
 "families":[{"family":"F2","role":"wife","partner":{"key":"I2","name":"Marco Bianchi","surname":"Bianchi","sex":"M"},
              "married":{"tag":"MARR","label":"Married","date":"1875","year":1875},"divorced":false,"hidden":true,
              "children":[{"key":"I6","name":"Luca Bianchi"}]}],
 "notes":["n"],"photos":[{"url":"/u?sig=1","file":"p.jpg","title":"","date":"","crop":{"left":1,"top":2,"width":3,"height":4}},
                         {"url":null,"file":"q.jpg","title":"Q","date":"","crop":null}],
 "records":[{"key":"S1","kind":"sources","title":"Register"}],
 "fields":{"given":"Maria","birth.date":"12 JUN 1850"},
 "somethingNew":42}
"""

struct ModelTests {
    @Test func testReadsAPerson() throws {
        let p = Model.Person.from(try Json.parseObject(modelTestPerson))
        XCTAssertEqual("I1", p.key)
        XCTAssertEqual("Mimi", p.nicknames.first)
        XCTAssertNil(p.events[1].year)
        XCTAssertEqual("Sailor", p.events[1].value)
        XCTAssertNil(p.parents.first?.mother)
        XCTAssertEqual(Model.Crop(1, 2, 3, 4), p.photos.first?.crop)
        XCTAssertNil(p.photos[1].url)
        XCTAssertNil(p.photos[1].crop)
        XCTAssertEqual("12 JUN 1850", p.fields["birth.date"])
        XCTAssertEqual("1875", p.families.first?.married?.date)
        XCTAssertEqual(true, p.families.first?.hidden)
    }

    @Test func testListsEveryoneWhoCanBeUnlinkedWithTheirPath() throws {
        let p = Model.Person.from(try Json.parseObject(modelTestPerson))
        XCTAssertEqual(["father", "siblings/I5", "spouses/I2", "children/I6"], p.relatives().map { $0.unlinkPath })
    }

    @Test func testReadsPedigreeAndDescendants() throws {
        let ped = Model.Pedigree.from(try Json.parseObject(
            "{\"key\":\"I1\",\"name\":\"A\",\"father\":{\"key\":\"I2\",\"name\":\"B\",\"father\":null,\"mother\":null},\"mother\":null}"))!
        XCTAssertEqual("I2", ped.father?.person.key)
        XCTAssertTrue(ped.mother == nil)
        let d = Model.Descendants.from(try Json.parseObject(
            "{\"key\":\"I1\",\"families\":[{\"family\":\"F1\",\"partner\":null,\"children\":[{\"key\":\"I3\",\"families\":[]}]}]}"))
        XCTAssertEqual("I3", d.families.first?.children.first?.person.key)
    }

    @Test func testReadsAFile() throws {
        let f = Model.FileInfo.from(try Json.parseObject("""
            {"id":"a9","name":"f.ged","path":"/f.ged","gedcom":"5.5.1","encoding":"UTF-8","people":41,"families":13,
             "records":{"notes":0,"sources":2,"media":5},"dirty":true,"dirtyCount":2,"changedOnDisk":false,
             "revision":7,"home":"I1","warnings":["w"]}
            """))
        XCTAssertEqual(2, f.sources)
        XCTAssertEqual(2, f.dirtyCount)
        XCTAssertEqual(["w"], f.warnings)
    }

    @Test func testSummaryCropWhenTheDaemonSendsIt() throws {
        let with = Model.PersonSummary.from(try Json.parseObject(
            "{\"key\":\"I1\",\"photo\":\"/p\",\"photoCrop\":{\"left\":10,\"top\":0,\"width\":200,\"height\":260}}"))
        XCTAssertTrue(with.cropKnown)
        XCTAssertEqual(Model.Crop(10, 0, 200, 260), with.photoCrop)
        let none = Model.PersonSummary.from(try Json.parseObject("{\"key\":\"I1\",\"photo\":\"/p\",\"photoCrop\":null}"))
        XCTAssertTrue(none.cropKnown)
        XCTAssertNil(none.photoCrop)
        let older = Model.PersonSummary.from(try Json.parseObject("{\"key\":\"I1\",\"photo\":\"/p\"}"))
        XCTAssertFalse(older.cropKnown)
    }

    @Test func testUnnamedPeopleStillHaveALabel() throws {
        let s = Model.PersonSummary.from(try Json.parseObject("{\"key\":\"I9\",\"name\":\"\"}"))
        XCTAssertEqual("Unnamed (I9)", s.displayName)
    }

    @Test func testApproximateYearsReadAsCirca() throws {
        XCTAssertEqual("1850–c. 1920", Model.approx("1850–~1920"))
        XCTAssertEqual("c. 1825–1880", Model.approx("~1825–1880"))
        XCTAssertEqual("b. 1852", Model.approx("b. 1852"))
        XCTAssertEqual("", Model.approx(""))
        let p = Model.PersonSummary.from(try Json.parseObject(
            "{\"key\":\"I1\",\"born\":\"1850\",\"died\":\"~1920\",\"lifespan\":\"1850–~1920\"}"))
        XCTAssertEqual("1850–c. 1920", p.lifespan)
        XCTAssertEqual("c. 1920", p.died)
    }

    @Test func testMediaThumbnailsOnlyForPictures() {
        XCTAssertEqual("/f", Model.RecordSummary("M1", "media", "", 1, "/f", "image/jpeg").thumbnail)
        XCTAssertNil(Model.RecordSummary("M2", "media", "", 1, "/f", "application/pdf").thumbnail)
        XCTAssertNil(Model.RecordSummary("M3", "media", "", 1, nil, nil).thumbnail)
    }

    @Test func testNumbersAndTextAreReadLeniently() throws {
        let m = try Json.parseObject("{\"a\":1.9,\"b\":\"x\",\"c\":true,\"d\":null,\"e\":7}")
        XCTAssertEqual(1, Model.num(m, "a"))
        XCTAssertEqual(0, Model.num(m, "b"))
        XCTAssertEqual("true", Model.str(m, "c"))
        XCTAssertEqual("", Model.str(m, "d"))
        XCTAssertEqual("7", Model.str(m, "e"))
        XCTAssertEqual("1.9", Model.str(m, "a"))
    }
}
