import XCTest
@testable import TermCore

final class ListeningPortsTests: XCTestCase {
    func testSS() {
        let output = """
        LISTEN 0      4096   127.0.0.53%lo:53        0.0.0.0:*
        LISTEN 0      128          0.0.0.0:22        0.0.0.0:*
        LISTEN 0      511        127.0.0.1:8000      0.0.0.0:*
        LISTEN 0      511                *:5173            *:*
        LISTEN 0      128             [::]:22           [::]:*
        LISTEN 0      511            [::1]:3000         [::]:*
        """
        XCTAssertEqual(ListeningPorts.parse(output), [53, 3000, 5173, 8000])
    }

    func testNetstatLinuxAndBusyBox() {
        let output = """
        Active Internet connections (only servers)
        Proto Recv-Q Send-Q Local Address           Foreign Address         State
        tcp        0      0 0.0.0.0:22              0.0.0.0:*               LISTEN
        tcp        0      0 127.0.0.1:5432          0.0.0.0:*               LISTEN
        tcp6       0      0 :::8080                 :::*                    LISTEN
        """
        XCTAssertEqual(ListeningPorts.parse(output), [5432, 8080])
    }

    func testNetstatBSD() {
        let output = """
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)
        tcp4       0      0  127.0.0.1.3000         *.*                    LISTEN
        tcp46      0      0  *.8080                 *.*                    LISTEN
        tcp4       0      0  10.0.0.5.51234         1.2.3.4.443            ESTABLISHED
        """
        XCTAssertEqual(ListeningPorts.parse(output), [3000, 8080])
    }

    func testNothing() {
        XCTAssertEqual(ListeningPorts.parse(""), [])
        XCTAssertEqual(ListeningPorts.parse("sh: ss: not found"), [])
    }
}
