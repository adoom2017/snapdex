import Testing
@testable import SnapdexCore

@Suite("QueryParser and QueryRouter Tests")
struct QueryParserAndRouterTests {
    @Test("PRD Case 1: pure keyword `report` routes to fastPrimary")
    func testPureKeywordRouting() {
        let ast = QueryParser.parse("report")
        #expect(ast.keywords == ["report"])
        #expect(ast.filters.isEmpty)

        let routeNoContent = QueryRouter.route(ast: ast, includeContentSearch: false, isFastIndexAvailable: true)
        #expect(routeNoContent == .fastPrimary(runSlowSupplement: false, spotlightQuery: nil))

        let routeWithContent = QueryRouter.route(ast: ast, includeContentSearch: true, isFastIndexAvailable: true)
        #expect(routeWithContent == .fastPrimary(
            runSlowSupplement: true,
            spotlightQuery: "kMDItemTextContent == \"*report*\"cd"
        ))
    }

    @Test("PRD Case 2: `ext:pdf size:greater than 10mb` routes to fastOnly")
    func testExtAndNaturalSizeRouting() {
        let ast = QueryParser.parse("ext:pdf size:greater than 10mb")
        #expect(ast.keywords.isEmpty)
        #expect(ast.filters == [
            .extensions(["pdf"]),
            .size(.greaterThan(10 * 1024 * 1024))
        ])

        let route = QueryRouter.route(ast: ast, includeContentSearch: true, isFastIndexAvailable: true)
        #expect(route == .fastOnly)
    }

    @Test("PRD Case 3: `content:季度总结` routes to slowOnly")
    func testContentOnlyRouting() {
        let ast = QueryParser.parse("content:季度总结")
        #expect(ast.keywords.isEmpty)
        #expect(ast.filters == [.content("季度总结")])

        let route = QueryRouter.route(ast: ast, includeContentSearch: false, isFastIndexAvailable: true)
        #expect(route == .slowOnly(spotlightQuery: "kMDItemTextContent == \"*季度总结*\"cd"))
    }

    @Test("PRD Case 4: `report tag:重要` routes to dualIntersection")
    func testDualIntersectionRouting() {
        let ast = QueryParser.parse("report tag:重要")
        #expect(ast.keywords == ["report"])
        #expect(ast.filters == [.tag("重要")])

        let route = QueryRouter.route(ast: ast, includeContentSearch: false, isFastIndexAvailable: true)
        #expect(route == .dualIntersection(
            spotlightQuery: "(kMDItemUserTags == \"重要\"cd || kMDItemUserTags == \"重要\\n*\"cd)"
        ))
    }

    @Test("Various size expressions, quoted phrases, and kind aliases")
    func testAdvancedSyntaxParsing() {
        let ast = QueryParser.parse("\"annual report\" ext:pdf,md size:1mb..50mb kind:图片")
        #expect(ast.keywords == ["annual report"])
        #expect(ast.filters.contains(.extensions(["pdf", "md"])))
        #expect(ast.filters.contains(.size(.range((1024 * 1024)...(50 * 1024 * 1024)))))
        #expect(ast.filters.contains(.builtinKind(.image)))
    }

    @Test("Graceful degradation to Spotlight when fast index is unavailable")
    func testPermissionDegradationFallback() {
        let ast = QueryParser.parse("report ext:pdf")
        let route = QueryRouter.route(ast: ast, includeContentSearch: false, isFastIndexAvailable: false)
        if case .slowOnly(let query) = route {
            #expect(query.contains("kMDItemFSName == \"*report*\"cd"))
            #expect(query.contains("kMDItemFSName == \"*.pdf\"cd"))
        } else {
            Issue.record("Expected slowOnly fallback route when fast index is unavailable")
        }
    }

    @Test("Spotlight fallback mode allows 2-char English filename queries and gates 1-char")
    func testFallbackShortEnglishMinimumLength() {
        let oneCharAST = QueryParser.parse("a")
        #expect(!SpotlightPredicateCompiler.meetsFallbackMinimumLength(ast: oneCharAST))

        let twoCharAST = QueryParser.parse("pr")
        #expect(SpotlightPredicateCompiler.meetsFallbackMinimumLength(ast: twoCharAST))

        let route = QueryRouter.route(ast: twoCharAST, includeContentSearch: false, isFastIndexAvailable: false)
        #expect(route == .slowOnly(
            spotlightQuery: "(kMDItemFSName == \"*pr*\"cd || kMDItemDisplayName == \"*pr*\"cd || kMDItemAlternateNames == \"*pr*\"cd)"
        ))

        let zhAST = QueryParser.parse("微信")
        #expect(SpotlightPredicateCompiler.meetsFallbackMinimumLength(ast: zhAST))
        let zhRoute = QueryRouter.route(ast: zhAST, includeContentSearch: false, isFastIndexAvailable: false)
        #expect(zhRoute == .slowOnly(
            spotlightQuery: "(kMDItemFSName == \"*微信*\"cd || kMDItemDisplayName == \"*微信*\"cd || kMDItemAlternateNames == \"*微信*\"cd)"
        ))
    }
}
