import XCTest
@testable import GluonCore

final class ValveClientTests: XCTestCase {
    /// The shape of Valve's client manifest: KeyValues text, tab indented, one block per package.
    private let manifest = """
        "ubuntu12"
        {
        \t"version"\t\t"1792618285"
        \t"public_all"
        \t{
        \t\t"file"\t\t"public_all.zip.f7b7"
        \t\t"size"\t\t"32358846"
        \t\t"sha2"\t\t"c3cf"
        \t}
        \t"bins_misc_ubuntu12"
        \t{
        \t\t"file"\t\t"bins_misc_ubuntu12.zip.f8ce"
        \t\t"size"\t\t"29388966"
        \t\t"sha2"\t\t"81ce"
        \t\t"zipvz"\t\t"bins_misc_ubuntu12.zip.vz.c1fe_19812282"
        \t}
        }
        """

    func testFindsAPackageByName() {
        XCTAssertEqual(ValveClient.package(named: "bins_misc_ubuntu12", in: manifest),
                       ValveClientPackage(name: "bins_misc_ubuntu12", file: "bins_misc_ubuntu12.zip.f8ce",
                                          size: 29_388_966, sha2: "81ce"))
    }

    func testAnUnknownOrIncompletePackageIsNil() {
        XCTAssertNil(ValveClient.package(named: "bins_misc_osx", in: manifest))
        XCTAssertNil(ValveClient.package(named: "bins_misc_ubuntu12", in: "\"ubuntu12\"\n{\n\"bins_misc_ubuntu12\"\n{\n"
            + "\"file\" \"x.zip\"\n\"size\" \"12\"\n}\n}\n"))
        XCTAssertNil(ValveClient.package(named: "bins_misc_ubuntu12", in: "<html>404 Not Found</html>"))
    }

    func testTheDownloadURLIsBelowValvesClientCDN() {
        XCTAssertEqual(ValveClient.url(of: "steam_client_ubuntu12").absoluteString,
                       "https://client-update.steamstatic.com/steam_client_ubuntu12")
    }
}

final class LegacyCompatRecordTests: XCTestCase {
    private let package = ValveClientPackage(name: "bins_misc_ubuntu12", file: "f.zip", size: 1, sha2: "aa")

    func testAFreshInstallNeedsTheFetch() {
        XCTAssertTrue(LegacyCompatRecord.needsFetch(installed: nil, filesPresent: false, available: package))
    }

    func testTheSamePackageWithItsFilesNeedsNothing() {
        let record = LegacyCompatRecord(package: package)
        XCTAssertFalse(LegacyCompatRecord.needsFetch(installed: record, filesPresent: true, available: package))
    }

    func testAChangedPackageOrAMissingFileNeedsTheFetch() {
        let record = LegacyCompatRecord(package: package)
        var newer = package
        newer.sha2 = "bb"
        XCTAssertTrue(LegacyCompatRecord.needsFetch(installed: record, filesPresent: true, available: newer))
        XCTAssertTrue(LegacyCompatRecord.needsFetch(installed: record, filesPresent: false, available: package))
    }

    func testTheRecordRoundTripsThroughJSON() throws {
        let record = LegacyCompatRecord(package: package)
        XCTAssertEqual(try LegacyCompatRecord.decode(record.encoded()), record)
        XCTAssertNil(try? LegacyCompatRecord.decode(Data("not json".utf8)))
    }
}
