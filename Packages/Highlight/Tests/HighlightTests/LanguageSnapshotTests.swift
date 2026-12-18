import Foundation
import Highlight
import Testing

/// One highlight snapshot per language added in M3-09. Each case is a short file in that
/// language and the spans expected on every line, as "kind:text". The expectations were
/// produced with py-tree-sitter running the same grammar and query with the same precedence
/// rule (innermost capture wins, later pattern wins on a tie), then read through by hand.
struct LanguageSnapshotTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let grammar: String
        let source: String
        let lines: [[String]]
        var testDescription: String { grammar }
    }

    static let cases: [Case] = [
        // C++
        Case(grammar: "cpp",
             source: "template <typename T> class Box final {\n  auto get() const -> T { return this->v; }  // c\n};\n",
             lines: [
            [
                "keyword:template", "operator:<", "keyword:typename", "type:T", "operator:>", "keyword:class",
                "type:Box", "keyword:final"
            ],
            [
                "type:auto", "function:get", "keyword:const", "operator:->", "type:T", "keyword:return",
                "constant:this", "operator:->", "property:v", "punctuation:;", "comment:// c"
            ],
            ["punctuation:;"],
        ]),
        // Rust
        Case(grammar: "rust",
             source: "#[derive(Debug)]\nconst MAX: u32 = 10; // note\nfn main() { println!(\"hi\\n\"); Some(1.5); }\n",
             lines: [
            ["attribute:#", "punctuation:[", "attribute:derive", "punctuation:(", "type:Debug", "punctuation:)]"],
            [
                "keyword:const", "constant:MAX", "punctuation::", "type:u32", "operator:=", "number:10",
                "punctuation:;", "comment:// note"
            ],
            [
                "keyword:fn", "function:main", "punctuation:()", "punctuation:{", "function:println!",
                "punctuation:(", "string:\"hi", "escape:\\n", "string:\"", "punctuation:);", "function:Some",
                "punctuation:(", "number:1.5", "punctuation:);", "punctuation:}"
            ],
        ]),
        // Go
        Case(grammar: "go",
             source: "func (s *Server) Greet(name string) error {\n\tn := len(name) + 1\n\treturn nil\n}\n",
             lines: [
            [
                "keyword:func", "punctuation:(", "variable:s", "operator:*", "type:Server", "punctuation:)",
                "function:Greet", "punctuation:(", "variable:name", "type:string", "punctuation:)", "type:error",
                "punctuation:{"
            ],
            [
                "variable:n", "operator::=", "function:len", "punctuation:(", "variable:name", "punctuation:)",
                "operator:+", "number:1"
            ],
            ["keyword:return", "constant:nil"],
            ["punctuation:}"],
        ]),
        // Java
        Case(grammar: "java",
             source: "@Override\nstatic final int MAX_SIZE = 0x10; // c\n",
             lines: [
            ["operator:@", "attribute:Override"],
            [
                "keyword:static", "keyword:final", "type:int", "constant:MAX_SIZE", "operator:=", "number:0x10",
                "punctuation:;", "comment:// c"
            ],
        ]),
        // Kotlin
        Case(grammar: "kotlin",
             source: "data class User(val name: String, val age: Int = 0)\nfun greet(u: User): String { return \"hi\" }\n",
             lines: [
            [
                "keyword:data", "keyword:class", "type:User", "punctuation:(", "keyword:val", "property:name",
                "punctuation::", "type:String", "punctuation:,", "keyword:val", "property:age", "punctuation::",
                "type:Int", "operator:=", "number:0", "punctuation:)"
            ],
            [
                "keyword:fun", "function:greet", "punctuation:(", "variable:u", "punctuation::", "type:User",
                "punctuation:):", "type:String", "punctuation:{", "keyword:return", "string:\"hi\"", "punctuation:}"
            ],
        ]),
        // Shell
        Case(grammar: "bash",
             source: "set -eu\nfor f in \"$@\"; do echo \"${f}\" > /dev/null; done\n",
             lines: [
            ["function:set", "constant:-eu"],
            [
                "keyword:for", "property:f", "keyword:in", "string:\"", "operator:$", "string:@\"", "keyword:do",
                "function:echo", "string:\"${", "property:f", "string:}\"", "operator:>", "keyword:done"
            ],
        ]),
        // YAML
        Case(grammar: "yaml",
             source: "runs-on: &os macos-15\ntimeout: 30 # c\nenv: {KEY: \"v\"}\n",
             lines: [
            ["property:runs-on", "punctuation::", "punctuation:&", "label:os", "string:macos-15"],
            ["property:timeout", "punctuation::", "number:30", "comment:# c"],
            [
                "property:env", "punctuation::", "punctuation:{", "property:KEY", "punctuation::", "string:\"v\"",
                "punctuation:}"
            ],
        ]),
        // TOML
        Case(grammar: "toml",
             source: "[package]\nname = \"zdd\" # c\nedition.workspace = true\n",
             lines: [
            ["punctuation:[", "type:package", "punctuation:]"],
            ["property:name", "operator:=", "string:\"zdd\"", "comment:# c"],
            ["property:edition", "punctuation:.", "property:workspace", "operator:=", "constant:true"],
        ]),
        // HTML
        Case(grammar: "html",
             source: "<div class=\"a\"><!-- c --></div>\n",
             lines: [
            [
                "punctuation:<", "tag:div", "attribute:class", "string:a", "punctuation:>", "comment:<!-- c -->",
                "punctuation:</", "tag:div", "punctuation:>"
            ],
        ]),
        // CSS
        Case(grammar: "css",
             source: ":root { --gap: 4px; }\n.box > a:hover { margin: var(--gap) 1.5em !important; }\n",
             lines: [
            [
                "punctuation::", "attribute:root", "punctuation:{", "variable:--gap", "punctuation::", "number:4",
                "type:px", "punctuation:;", "punctuation:}"
            ],
            [
                "punctuation:.", "property:box", "operator:>", "tag:a", "punctuation::", "attribute:hover",
                "punctuation:{", "property:margin", "punctuation::", "function:var", "punctuation:(",
                "variable:--gap", "punctuation:)", "number:1.5", "type:em", "keyword:!important", "punctuation:;",
                "punctuation:}"
            ],
        ]),
        // SQL
        Case(grammar: "sql",
             source: "SELECT u.id, count(*) AS n FROM users u\nWHERE u.score > 1.5; -- c\n",
             lines: [
            [
                "keyword:SELECT", "type:u", "punctuation:.", "property:id", "punctuation:,", "function:count",
                "punctuation:(", "operator:*", "punctuation:)", "keyword:AS", "variable:n", "keyword:FROM",
                "type:users", "variable:u"
            ],
            [
                "keyword:WHERE", "type:u", "punctuation:.", "property:score", "operator:>", "number:1.5",
                "punctuation:;", "comment:-- c"
            ],
        ]),
        // Verilog
        Case(grammar: "verilog",
             source: "module counter (input wire clk, output reg [3:0] q);\n  always @(posedge clk) q <= q + 4'b0001; // c\nendmodule\n",
             lines: [
            [
                "keyword:module", "type:counter", "punctuation:(", "keyword:input", "type:wire", "property:clk",
                "punctuation:,", "keyword:output", "type:reg", "punctuation:[", "number:3", "punctuation::",
                "number:0", "punctuation:]", "property:q", "punctuation:);"
            ],
            [
                "keyword:always", "punctuation:@(", "keyword:posedge", "variable:clk", "punctuation:)", "variable:q",
                "operator:<=", "variable:q", "operator:+", "number:4'b0001", "punctuation:;", "comment:// c"
            ],
            ["keyword:endmodule"],
        ]),
        // Makefile
        Case(grammar: "make",
             source: "CC ?= clang\n.PHONY: all\napp: $(OBJS)\n",
             lines: [
            ["constant:CC", "operator:?=", "string:clang"],
            ["constant:.PHONY", "punctuation::"],
            ["function:app", "punctuation::", "punctuation:$(", "constant:OBJS", "punctuation:)"],
        ]),
        // CMake
        Case(grammar: "cmake",
             source: "project(app C)\nset(SRCS main.c \"util.c\") # c\ntarget_link_libraries(app PRIVATE ${LIBS})\n",
             lines: [
            ["function:project", "punctuation:(", "punctuation:)"],
            ["function:set", "punctuation:(", "constant:SRCS", "string:\"util.c\"", "punctuation:)", "comment:# c"],
            [
                "function:target_link_libraries", "punctuation:(", "constant:PRIVATE", "punctuation:${",
                "variable:LIBS", "punctuation:})"
            ],
        ]),
        // Device Tree
        Case(grammar: "devicetree",
             source: "led0: led@40 {\n\tgpios = <&gpio0 13 GPIO_ACTIVE_LOW>; /* c */\n};\n",
             lines: [
            ["label:led0", "tag:led", "tag:40", "punctuation:{"],
            [
                "property:gpios", "operator:=", "punctuation:<", "operator:&", "constant:gpio0", "number:13",
                "constant:GPIO_ACTIVE_LOW", "punctuation:>;", "comment:/* c */"
            ],
            ["punctuation:};"],
        ]),
    ]

    @Test(arguments: LanguageSnapshotTests.cases)
    func snapshot(_ c: Case) async throws {
        let bytes = Array(c.source.utf8)
        let result = try #require(try await Highlighter().highlight(bytes, grammar: c.grammar))
        #expect(result.lineCount == c.lines.count + 1, "every line, plus the empty one after the last newline")
        for (index, expected) in c.lines.enumerated() {
            let start = result.lineStarts[index]
            let got = result.spans(line: index + 1).map { span in
                "\(span.token):" + String(decoding: bytes[(start + span.range.lowerBound)..<(start + span.range.upperBound)],
                                         as: UTF8.self)
            }
            #expect(got == expected, "line \(index + 1)")
        }
    }

    /// Every language in the registry that has a grammar is reached from a typical file name.
    @Test func pathsReachTheNewGrammars() {
        let paths = [
            "src/a.cpp": "cpp", "include/a.hpp": "cpp", "src/main.rs": "rust", "cmd/main.go": "go",
            "App.java": "java", "build.gradle.kts": "kotlin", "Main.kt": "kotlin", "run.sh": "bash",
            ".zshrc": "bash", ".github/workflows/ci.yml": "yaml", "Cargo.toml": "toml", "Cargo.lock": "toml",
            "index.html": "html", "site.css": "css", "schema.sql": "sql", "rtl/top.v": "verilog",
            "rtl/top.sv": "verilog", "Makefile": "make", "rules.mk": "make", "CMakeLists.txt": "cmake",
            "cmake/deps.cmake": "cmake", "boards/x.dts": "devicetree", "boards/x.dtsi": "devicetree",
            "app.overlay": "devicetree",
        ]
        for (path, grammar) in paths {
            #expect(Highlighter.grammar(forPath: path) == grammar, "\(path)")
        }
        #expect(Highlighter.grammar(forPath: "Sources/a.m") == nil, "Objective-C has no grammar and stays plain")
    }
}
