import Foundation
import GedcomClient
import GedcomCore
@testable import GedcomDaemon
import GedcomJSON
import Testing

/// Everything the apps show can be edited: each event (its type, date,
/// place, value), notes, further names, nicknames, family events, and the
/// lines of notes, sources and media. Over real HTTP, then saved and read back.
/// Port of `EditEverythingTest`.
@Suite final class EditEverythingTests {
    static let GED = """
        0 HEAD
        1 GEDC
        2 VERS 5.5.1
        1 CHAR UTF-8
        0 @I0@ INDI
        1 NAME Tomás Iker /Fábregas/
        2 NICK Adri
        1 NAME Iker /Fábregas/
        2 TYPE aka
        1 SEX M
        1 BIRT
        2 DATE 14 MAR 1979
        2 PLAC Segovia, Spain
        1 RESI
        2 DATE 1979
        1 RESI
        2 DATE 1981
        1 RESI
        2 DATE 2005
        1 GRAD
        2 TYPE Técnico Químico
        2 NOTE IESA, Segovia.
        1 OCCU Engineer
        1 NOTE Likes trains.
        1 NOTE @N1@
        1 FAMS @F1@
        0 @I1@ INDI
        1 NAME Ana /Pérez/
        1 SEX F
        1 FAMS @F1@
        0 @F1@ FAM
        1 HUSB @I0@
        1 WIFE @I1@
        1 MARR
        2 DATE 2010
        0 @N1@ NOTE Shared research note.
        0 @S1@ SOUR
        1 TITL Parish register
        1 AUTH Unknown
        0 TRLR

        """

    let t: TestServer
    var client: DaemonClient { t.client }
    let ged: URL
    let id: String

    init() throws {
        t = try TestServer()
        ged = t.dir.appendingPathComponent("tomas.ged")
        write(EditEverythingTests.GED, to: ged)
        id = try t.client.post("files", obj("path", ged.path)).string("id")!
    }

    func f(_ rest: String) -> String { "files/" + id + "/" + rest }

    func event(_ person: JsonObject, _ ref: String) -> JsonObject {
        guard let e = list(person["events"]).first(where: { $0["ref"] == .string(ref) }) else {
            Issue.record(Comment(rawValue: "no " + ref))
            return JsonObject()
        }
        return e
    }

    func saved() throws -> String {
        _ = try client.post(f("save"), obj())
        return read(ged)
    }

    @Test func everyEventShowsItsRefAndFields() throws {
        let p = try client.get(f("people/I0"))
        XCTAssertEqual(["BIRT:0", "RESI:0", "RESI:1", "RESI:2", "GRAD:0", "OCCU:0"], list(p["events"]).map { $0["ref"] ?? .null })
        let grad = event(p, "GRAD:0")
        XCTAssertEqual(.object(["type": "Técnico Químico", "date": "", "place": "", "value": ""]), grad["fields"])
        XCTAssertEqual(true, grad["details"], "its note would go with it")
        XCTAssertEqual(.object(["type": "", "date": "", "place": "", "value": "Engineer"]), event(p, "OCCU:0")["fields"])
        XCTAssertEqual(.array([.object(obj("ref", "NOTE:0", "text", "Likes trains.", "shared", nil)),
                               .object(obj("ref", "NOTE:1", "text", "Shared research note.", "shared", "N1"))]), p["noteItems"])
        let other = list(p["otherNames"])[0]
        XCTAssertEqual("NAME:1", other["ref"])
        XCTAssertEqual(.object(["given": "Iker", "surname": "Fábregas", "type": "aka"]), other["fields"])
    }

    @Test func editingAddingAndRemovingEvents() throws {
        let reply = try client.post(f("people/I0/edit"), obj("events", [
            obj("ref", "GRAD:0", "seen", obj("date", ""), "set", obj("date", "dec 1997", "type", "Técnico en Química")),
            obj("ref", "RESI:1", "seen", obj("date", "1981"), "set", obj("place", "Serrano 101, Segovia")),
            obj("ref", "RESI:2", "seen", obj("date", "2005"), "remove", true),
            obj("add", "EVEN", "set", obj("type", "First communion", "date", "oct 1988")),
            obj("ref", "OCCU:0", "seen", obj("value", "Engineer"), "set", obj("value", "Chemical engineer")),
        ]))
        let p = map(reply["person"])
        XCTAssertEqual("DEC 1997", map(event(p, "GRAD:0")["fields"])["date"])
        XCTAssertEqual("Técnico en Química", map(event(p, "GRAD:0")["fields"])["type"])
        XCTAssertEqual(["BIRT:0", "RESI:0", "RESI:1", "EVEN:0", "GRAD:0", "OCCU:0"], list(p["events"]).map { $0["ref"] ?? .null }, "in date order")
        XCTAssertEqual(7, list(reply["changes"]).count,
                       "two parts of the graduation, a place, a removal, two parts of the new event, the occupation")

        let text = try saved()
        XCTAssertTrue(text.contains("1 GRAD\n2 TYPE Técnico en Química\n2 DATE DEC 1997\n2 NOTE IESA, Segovia.\n"), text)
        XCTAssertTrue(text.contains("1 RESI\n2 DATE 1981\n2 PLAC Serrano 101, Segovia\n"), text)
        XCTAssertFalse(text.contains("2 DATE 2005"), text)
        XCTAssertTrue(text.contains("1 EVEN\n2 TYPE First communion\n2 DATE OCT 1988\n"), text)
        XCTAssertTrue(text.contains("1 OCCU Chemical engineer\n"), text)
    }

    @Test func anEventChangedElsewhereIsAConflictAndNothingIsApplied() throws {
        _ = try client.post(f("people/I0/edit"), obj("events", [obj("ref", "RESI:1", "seen", obj("date", "1981"), "set", obj("date", "1982"))]))
        let e = refusal { try self.client.post(self.f("people/I0/edit"), obj(
            "set", obj("given", "Tomás"), "seen", obj("given", "Tomás Iker"),
            "events", [obj("ref", "RESI:1", "seen", obj("date", "1981"), "set", obj("date", "1983"))])) }
        XCTAssertEqual(409, e.status)
        XCTAssertTrue(e.message.contains("RESI:1.date is now '1982' (was '1981')"), e.message)
        let p = try client.get(f("people/I0"))
        XCTAssertEqual("Tomás Iker", map(p["fields"])["given"], "the name was not changed either")
    }

    @Test func badValuesAreRefusedWithNothingApplied() throws {
        let e = refusal { try self.client.post(self.f("people/I0/edit"), obj("events", [
            obj("ref", "RESI:0", "seen", obj("date", "1979"), "set", obj("date", "1978")),
            obj("add", "EVEN", "set", obj("date", "1990"))])) }
        XCTAssertEqual(422, e.status)
        XCTAssertTrue(e.message.contains("needs a type"), e.message)
        XCTAssertEqual("1979", map(event(try client.get(f("people/I0")), "RESI:0")["fields"])["date"])

        XCTAssertEqual(422, status { try self.client.post(self.f("people/I0/edit"),
                                                          obj("events", [obj("add", "MARR", "set", obj("date", "1990"))])) },
                       "a marriage is the family's")
    }

    @Test func notesNamesAndNicknames() throws {
        let reply = try client.post(f("people/I0/edit"), obj(
            "notes", [obj("ref", "NOTE:0", "seen", obj("text", "Likes trains."), "set", obj("text", "Likes trains\nand boats.")),
                      obj("add", "", "set", obj("text", "Moved to Lisbon in 2018."))],
            "names", [obj("ref", "NAME:1", "seen", obj("given", "Iker"), "set", obj("given", "Iker A.")),
                      obj("add", "", "set", obj("given", "Tomás", "surname", "Fábregas García", "type", "birth"))],
            "nicknames", obj("seen", ["Adri"], "set", ["Adri", "Fer"])))
        let p = map(reply["person"])
        XCTAssertEqual(["Adri", "Fer"], p["nicknames"])
        let text = try saved()
        XCTAssertTrue(text.contains("1 NOTE Likes trains\n2 CONT and boats.\n"), text)
        XCTAssertTrue(text.contains("1 NOTE Moved to Lisbon in 2018.\n"), text)
        XCTAssertTrue(text.contains("1 NAME Iker A. /Fábregas/\n2 TYPE aka\n"), text)
        XCTAssertTrue(text.contains("1 NAME Tomás /Fábregas García/\n2 TYPE birth\n"), text)
        XCTAssertTrue(text.contains("2 NICK Adri\n2 NICK Fer\n"), text)

        let shared = refusal { try self.client.post(self.f("people/I0/edit"), obj("notes", [obj("ref", "NOTE:1", "set", obj("text", "x"))])) }
        XCTAssertEqual(422, shared.status)
        XCTAssertTrue(shared.message.contains("edit it on its own page"), shared.message)
    }

    @Test func familyEventsAndNotes() throws {
        let reply = try client.post(f("families/F1/edit"), obj(
            "events", [obj("ref", "MARR:0", "seen", obj("date", "2010"), "set", obj("date", "12 mar 2010", "place", "Segovia")),
                       obj("add", "ENGA", "set", obj("date", "2009"))],
            "notes", [obj("add", "", "set", obj("text", "Civil wedding."))]))
        let fam = map(reply["family"])
        XCTAssertEqual(["ENGA:0", "MARR:0"], list(fam["events"]).map { $0["ref"] ?? .null })
        let text = try saved()
        XCTAssertTrue(text.contains("1 MARR\n2 DATE 12 MAR 2010\n2 PLAC Segovia\n"), text)
        XCTAssertTrue(text.contains("1 WIFE @I1@\n1 ENGA\n2 DATE 2009\n1 MARR"), text)
        XCTAssertTrue(text.contains("1 NOTE Civil wedding.\n"), text)
    }

    @Test func linesOfSourcesAndNotes() throws {
        let src = try client.get(f("records/S1"))
        let lines = list(src["fields"])
        XCTAssertEqual(["0", "1"], lines.map { $0["ref"] ?? .null })
        XCTAssertEqual(true, lines[0]["editable"])

        _ = try client.post(f("records/S1/edit"), obj("lines", [
            obj("ref", "0", "seen", obj("value", "Parish register"), "set", obj("value", "Parish register of Segovia")),
            obj("ref", "1", "seen", obj("tag", "AUTH"), "remove", true),
            obj("add", "PUBL", "set", obj("value", "Diocese of Segovia"))]))
        _ = try client.post(f("records/N1/edit"), obj("seenText", "Shared research note.", "text", "Shared research note,\nupdated."))
        let text = try saved()
        XCTAssertTrue(text.contains("0 @S1@ SOUR\n1 TITL Parish register of Segovia\n1 PUBL Diocese of Segovia\n"), text)
        XCTAssertTrue(text.contains("0 @N1@ NOTE Shared research note,\n1 CONT updated.\n"), text)

        XCTAssertEqual(409, status { try self.client.post(self.f("records/S1/edit"), obj("lines", [
            obj("ref", "0", "seen", obj("value", "Parish register"), "set", obj("value", "Register"))])) })
    }
}
