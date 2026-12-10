import Testing
import Darwin

/// The server tests share one process with the server's real sockets. If this helper closes a descriptor
/// number twice, the second close can hit a server socket that was just given that number, and the server
/// library aborts the whole test run ("unacceptable errno 9 Bad file descriptor").
@Suite struct RawConnectionTests {
    @Test func testAClosedConnectionNeverClosesThatNumberAgain() throws {
        var pair: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let unrelated = open("/dev/null", O_RDONLY)
        try #require(unrelated >= 0)
        // High up, so nothing else is handed this number meanwhile: the system gives out the lowest free one.
        let number = fcntl(pair[0], F_DUPFD, min(getdtablesize(), 1024) - 8)
        try #require(number >= 0)
        Darwin.close(pair[0])
        defer { Darwin.close(number); Darwin.close(unrelated); Darwin.close(pair[1]) }

        do {
            let connection = RawConnection(fd: number)
            connection.close()
            // The number now belongs to someone else.
            try #require(dup2(unrelated, number) == number)
            connection.close()
            #expect(fcntl(number, F_GETFD) != -1, "a second close() closed someone else's descriptor")
            try #require(dup2(unrelated, number) == number)
        }
        #expect(fcntl(number, F_GETFD) != -1, "releasing the connection closed someone else's descriptor")
    }
}
