// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import JavaScriptCore
import MachO

/// Rewrites each piece of the agent's code before it runs, the way Node's REPL does, so it behaves
/// like a line typed into a REPL rather than a classic script:
///
/// - top-level `let`, `const`, `class` and `function` declarations become assignments to global
///   `var`s declared before the code, so variables persist between calls and a later call may
///   declare the same name again (a classic script throws "Can't create duplicate variable");
/// - the code runs inside `(async () => { … })()`, so top-level `await` parses;
/// - a final expression statement becomes the function's return value, which the output prints.
///
/// The wrapper opens on the code's first line and every edit keeps line breaks where they were, so
/// a line number in an error is a line of the agent's code. acorn parses; it runs in a context of
/// its own, where the agent's code can never reach or replace it.
struct CodeRewrite {
    private let rewrite: JSValue

    init(in machine: JSVirtualMachine) {
        let context: JSContext = JSContext(virtualMachine: machine)
        context.evaluateScript(Self.acornSource())
        rewrite = context.evaluateScript(Self.source)
    }

    enum Result: Equatable {
        case code(String)
        /// The code does not parse: acorn's message, without its position, and the line.
        case syntax(message: String, line: Int?)
    }

    func callAsFunction(_ code: String) -> Result {
        let unreadable = Result.syntax(message: "the code could not be read", line: nil)
        guard let reply = rewrite.call(withArguments: [code])?.toString() else { return unreadable }
        let fields: Reply
        do {
            fields = try JSONDecoder().decode(Reply.self, from: Data(reply.utf8))
        } catch {
            return unreadable
        }
        if let rewritten = fields.code { return .code(rewritten) }
        guard let message = fields.syntax else { return unreadable }
        return .syntax(message: message, line: fields.line)
    }

    private struct Reply: Decodable {
        let code: String?
        let syntax: String?
        let line: Int?
    }

    /// acorn, linked into this executable as the `__TEXT,__acorn` section (Package.swift).
    private static func acornSource() -> String {
        var size: UInt = 0
        guard let header = _dyld_get_image_header(0),
            let bytes = header.withMemoryRebound(
                to: mach_header_64.self, capacity: 1, { getsectiondata($0, "__TEXT", "__acorn", &size) })
        else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(size)), as: UTF8.self)
    }

    private static let source = #"""
        (function () {
          'use strict';
          const options = {
            ecmaVersion: 'latest', sourceType: 'script', locations: true,
            allowAwaitOutsideFunction: true, allowReturnOutsideFunction: true,
          };
          function names(pattern, into) {
            switch (pattern.type) {
              case 'Identifier': into.push(pattern.name); break;
              case 'ObjectPattern':
                for (const property of pattern.properties) {
                  names(property.type === 'RestElement' ? property.argument : property.value, into);
                }
                break;
              case 'ArrayPattern': for (const item of pattern.elements) if (item) names(item, into); break;
              case 'RestElement': names(pattern.argument, into); break;
              case 'AssignmentPattern': names(pattern.left, into); break;
            }
          }
          return function rewrite(code) {
            let tree;
            try {
              tree = acorn.parse(code, options);
            } catch (error) {
              const message = String(error.message).replace(/ \(\d+:\d+\)$/, '');
              return JSON.stringify({ syntax: message, line: error.loc ? error.loc.line : 0 });
            }
            const declared = [];
            const functions = [];
            const edits = [];
            // The statement whose value is the code's value: the last one, past any function
            // declarations after it, which are hoisted and so still defined when it returns.
            let last = tree.body.length - 1;
            while (last >= 0 && ['FunctionDeclaration', 'EmptyStatement'].includes(tree.body[last].type)) last -= 1;
            tree.body.forEach((node, index) => {
              if (node.type === 'VariableDeclaration' && ['let', 'const', 'var'].includes(node.kind)) {
                for (const declaration of node.declarations) {
                  names(declaration.id, declared);
                  if (!declaration.init && node.kind !== 'var') edits.push([declaration.id.end, 0, ' = undefined']);
                }
                edits.push([node.start, node.kind.length, 'void (']);
                edits.push([code[node.end - 1] === ';' ? node.end - 1 : node.end, 0, ')']);
              } else if (node.type === 'ClassDeclaration') {
                declared.push(node.id.name);
                edits.push([node.start, 0, node.id.name + ' = ']);
                edits.push([node.end, 0, ';']);
              } else if (node.type === 'FunctionDeclaration') {
                declared.push(node.id.name);
                functions.push(node.id.name);
              } else if (index === last && node.type === 'ExpressionStatement') {
                edits.push([node.expression.start, 0, 'return (']);
                edits.push([node.expression.end, 0, ')']);
              }
            });
            // From the end, so earlier positions stay valid; at one position, the later edit first,
            // which leaves the earlier one in front of it.
            const order = edits.map((edit, index) => [edit, index]);
            order.sort((a, b) => (b[0][0] - a[0][0]) || (b[1] - a[1]));
            let body = code;
            for (const [[position, removed, text]] of order) {
              body = body.slice(0, position) + text + body.slice(position + removed);
            }
            const unique = [...new Set(declared)];
            // A function declaration is hoisted inside the wrapper; copying it out at the start keeps
            // it for later calls and callable before its line, as in a script.
            const prefix = (unique.length ? 'var ' + unique.join(', ') + '; ' : '') + '(async () => { '
              + [...new Set(functions)].map((name) => 'globalThis.' + name + ' = ' + name + '; ').join('');
            return JSON.stringify({ code: prefix + body + '\n})()' });
          };
        })()
        """#
}
