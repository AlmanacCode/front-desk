// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The JavaScript that gives the agent's context its globals: `computer`, `ComputerError`,
/// `console`, and timers that refuse. It is a function of the runner's two native functions, so
/// neither is ever a global the agent's code could reach: `call(method, app, arguments)` asks the
/// host and returns the answer as JSON, `write(text)` sends console text.
///
/// Arguments are checked in Swift, not here: this only shapes values into objects (an element, an
/// app with its methods) and keeps the no-duplicates rule, because only JavaScript knows which
/// value the code passes to `console.log`.
enum Prelude {
    /// The URL the agent's code runs under; stack frames from it are the agent's own lines.
    static let codeURL = "computer-js-code"

    static let source = #"""
        (function (native, write, codeURL) {
          'use strict';
          let elementValues = new WeakSet();
          let printedValues = new WeakSet();
          let printedTexts = new Set();
          const failures = new WeakMap();
          const imageResults = new WeakSet();

          class ComputerError extends Error {}
          Object.defineProperty(ComputerError.prototype, 'name', { value: 'ComputerError', writable: true, configurable: true });

          // The line of the agent's code in the innermost of its own frames: where a call was made.
          function codeLine(stack) {
            for (const frame of String(stack || '').split('\n')) {
              const place = frame.slice(frame.lastIndexOf('@') + 1);
              if (!place.startsWith(codeURL + ':')) continue;
              const line = Number(place.slice(codeURL.length + 1).split(':')[0]);
              if (line > 0) return line;
            }
            return 0;
          }

          function call(app, method, args) {
            const answer = JSON.parse(native(method, app === null ? '' : JSON.stringify(app), JSON.stringify(args)));
            if (answer.error) {
              const error = new ComputerError(answer.error.detail);
              error.type = answer.error.type;
              error.category = answer.error.category;
              error.effect = answer.error.effect;
              failures.set(error, answer.error.key);
              throw error;
            }
            return answer;
          }

          function element(data) {
            const value = {
              id: data.id, role: data.role, title: data.title, description: data.description, value: data.value,
              placeholder: data.placeholder, help: data.help, identifier: data.identifier,
              settable: data.settable, states: data.states,
              actions: data.actions, parent: data.parent === undefined ? null : data.parent, depth: data.depth,
              line: data.line,
            };
            elementValues.add(value);
            return value;
          }

          function printedText(answer) {
            if (answer.printed) printedTexts.add(answer.text);
            return answer.text;
          }

          function makeApp(identity, codex = false) {
            const on = (method, ...args) => call(identity, method, args);
            const app = { name: identity.name, bundleId: identity.bundleId };
            if (codex) app.id = identity.bundleId;
            const methods = {
              state: (options) => printedText(on('state', options)),
              find: (words) => on('find', words).elements.map(element),
              waitFor: (words) => on('waitFor', words).elements.map(element),
              elements: () => on('elements').elements.map(element),
              tabStrip: () => on('tabStrip').elements.map(element),
              screenshot: (options) => {
                const answer = on('screenshot', options);
                const shot = { path: answer.screenshot.path, width: answer.screenshot.width, height: answer.screenshot.height };
                if (answer.printed) printedValues.add(shot);
                return shot;
              },
              window: (title, options) => {
                const answer = on('window', title, options);
                identity.windowNumber = answer.data;
                return printedText(answer);
              },
              windows: () => on('windows').titles,
              windowHandles: () => on('windowHandles').data.map(({id, title}) => ({
                id, title, app: makeApp({...identity, windowNumber: id}, codex),
              })),
              click: (target, options) => { on('click', target, options); },
              set: (target, text) => { on('set', target, text); },
              type: (text) => { on('type', text); },
              paste: (text) => { on('paste', text); },
              key: (keys) => { on('key', keys); },
              scroll: (target, direction, pages) => { on('scroll', target, direction, pages); },
              drag: (from, to) => { on('drag', from, to); },
              select: (target, text, options) => { on('select', target, text, options); },
              action: (target, name) => { on('action', target, name); },
              menu: (path) => { on('menu', path); },
            };
            // Compatibility aliases for the same operations.
            methods.getAXState = (options) => printedText(on('getAXState', options));
            methods.getScreenshot = methods.screenshot;
            methods.setValue = methods.set;
            methods.typeText = methods.type;
            methods.pressKey = methods.key;
            methods.selectText = methods.select;
            methods.performSecondaryAction = methods.action;
            if (codex) {
              methods.typeText = (...args) => { on('typeText', ...args); };
              methods.pressKey = (...args) => { on('pressKey', ...args); };
              methods.getScreenshot = (options) => {
                const answer = on('capture', options);
                const bytes = decodeJPEG(answer.jpeg);
                imageResults.add(bytes);
                if (answer.printed) printedValues.add(bytes);
                return bytes;
              };
              methods.getAXStateAndScreenshot = (options) => {
                const result = { state: methods.getAXState(options), screenshot: methods.getScreenshot({ emit: options?.emit }) };
                imageResults.add(result);
                if (options?.emit !== false) printedValues.add(result);
                return result;
              };
            }
            // Methods are not enumerable, so an app prints as {"name":…,"bundleId":…}.
            for (const name of Object.keys(methods)) Object.defineProperty(app, name, { value: methods[name] });
            return Object.freeze(app);
          }

          function makeTab({tabId, profileId}) {
            const on = (method, ...args) => call(null, 'browser.' + method, [{tabId, profileId}, ...args]);
            const tab = { tabId, id: String(tabId), profileId };
            const methods = {
              state: (options) => printedText(on('state', options)),
              find: (words) => (on('find', words).data || []).map(element),
              elements: () => (on('elements').data || []).map(element),
              screenshot: (options) => {
                const answer = on('screenshot', options);
                const shot = answer.data || { text: answer.text };
                if (answer.printed) printedValues.add(shot);
                return shot;
              },
              click: (target, options) => printedText(on('click', target, options)),
              set: (target, text) => printedText(on('set', target, text)),
              type: (text) => printedText(on('type', text)),
              paste: (text) => printedText(on('paste', text)),
              key: (keys) => printedText(on('key', keys)),
              scroll: (target, direction, pages) => printedText(on('scroll', target, direction, pages)),
              drag: (from, to) => printedText(on('drag', from, to)),
              upload: (target, files, receipt) => receipt === undefined
                ? printedText(on('upload', target, files))
                : tab.run([{ op: 'upload', target, files, receipt }]).outputs[0].value,
              goto: (url) => printedText(on('goto', url)),
              navigate: (url) => printedText(on('goto', url)),
              back: () => printedText(on('back')),
              forward: () => printedText(on('forward')),
              reload: () => printedText(on('reload')),
              eval: (expression) => on('eval', expression).data?.value,
              selection: () => on('selection').data?.selectedText ?? null,
              webmcp: (tool, input) => on('webmcp', tool, input).data,
              run: (steps, options) => {
                const answer = on('tx', steps, options);
                if (answer.printed && answer.text) printedTexts.add(answer.text);
                return answer.data || { text: answer.text };
              },
              fill: (target, value, options) => printedText(on('fill', target, value, options)),
              check: (target) => printedText(on('check', target)),
              uncheck: (target) => printedText(on('uncheck', target)),
              waitFor: (target, timeoutMs) => printedText(on('waitFor', target, timeoutMs)),
              read: (what) => on('read', what).data,
              ocr: (query) => on('ocr', query).data,
              clickText: (text) => printedText(on('clickText', text)),
              network: () => on('network').data || [],
              download: (target) => {
                const guid = tab.run([{ op: 'download', target }]).outputs?.[0]?.value;
                const entry = guid && on('network', guid).data?.find(item => item.guid === guid);
                if (!entry || !entry.file) throw Error('No verified file. Inspect tab.network(). Do not repeat the export.');
                return entry.file;
              },
              fetch: (url, options) => on('fetch', url, options).data,
              focus: () => { on('focus'); },
              close: () => { on('close'); },
              detach: () => { on('detach'); },
            };
            // Compatibility aliases for the browser tab handle.
            methods.getAXState = (options) => methods.state(options?.disableDiffing ? { ...options, full: true } : options);
            methods.getScreenshot = methods.screenshot;
            methods.setValue = methods.set;
            methods.typeText = (first, second) => {
              if (second === undefined) return methods.type(first);
              if (first !== null && first !== undefined) methods.click(first);
              return methods.type(second);
            };
            methods.pressKey = (first, second) => {
              if (second === undefined) return methods.key(first);
              if (first !== null && first !== undefined) methods.click(first);
              return methods.key(second);
            };
            for (const name of Object.keys(methods)) Object.defineProperty(tab, name, { value: methods[name] });
            return Object.freeze(tab);
          }

          function openOrSelectTab(target, options) {
            // A row from tabs() describes an existing page, even when it includes a URL.
            const row = typeof target === 'object' && target !== null ? target : null;
            if (row) target = row.tabId ?? row.id ?? row.url;
            const numeric = typeof target === 'number' ? target
              : (typeof target === 'string' && /^\d+$/.test(target.trim()) ? Number(target.trim()) : null);
            if (row && ('tabId' in row || 'id' in row) && numeric === null) {
              throw TypeError('Use a numeric tab ID from computer.tabs().');
            }
            const answer = numeric !== null
              ? call(null, 'browser.selectTab', [numeric, options, row?.profileId])
              : call(null, 'browser.openTab', [target, options]);
            if (answer.printed && answer.text) printedTexts.add(answer.text);
            if (!answer.data?.profileId || !Number.isSafeInteger(answer.data.tabId)) {
              throw Error('Check computer.tabs() before continuing. The tab could not be identified.');
            }
            return makeTab(answer.data);
          }

          const computer = {
            pdf: (options) => call(null, 'pdf', [options]).data,
            app: (name, options) => makeApp(call(null, 'app', [name, options]).app),
            apps: () => call(null, 'apps', []).apps,
            browsers: () => call(null, 'browser.browsers', []).data || [],
            tabs: (profile) => call(null, 'browser.tabs', profile == null ? [] : [profile]).data || [],
            tab: (target, options) => openOrSelectTab(target, options),
            newTab: (url, options) => openOrSelectTab(url, options),
            run: (first, second, third) => {
              const spec = typeof first === 'string'
                ? { ...(third || {}), url: first, steps: second || [] }
                : (first || {});
              const answer = call(null, 'browser.run', [spec]);
              if (answer.printed && answer.text) printedTexts.add(answer.text);
              return answer.data || { text: answer.text };
            },
            parallel: (tasks, options) => {
              const answer = call(null, 'browser.parallel', [tasks, options]);
              if (answer.printed && answer.text) printedTexts.add(answer.text);
              return answer.data || { text: answer.text };
            },
            skill: {
              list: () => call(null, 'browser.skill', ['list']).data || [],
              save: (name, spec) => call(null, 'browser.skill', ['save', name, spec]).data,
              run: (name, params) => {
                const answer = call(null, 'browser.skill', ['run', name, params || {}]);
                if (answer.printed && answer.text) printedTexts.add(answer.text);
                return answer.data || { text: answer.text };
              },
              delete: (name) => call(null, 'browser.skill', ['delete', name]).data,
            },
            jev: {
              status: () => call(null, 'browser.jev', ['status', {}]).data,
              enable: (apiKey) => call(null, 'browser.jev', ['enable', apiKey ? { apiKey } : {}]).data,
              disable: () => call(null, 'browser.jev', ['disable', {}]).data,
              choose: (state, instructions, criteria) =>
                call(null, 'browser.jev', ['choose', { state, instructions, criteria }]).data,
              verify: (state, assertion) =>
                call(null, 'browser.jev', ['verify', { state, assertion }]).data,
              locate: (target, instructions) => {
                const payload = typeof target === 'number'
                  ? { tabId: target, instructions }
                  : (typeof target === 'object' && target !== null && target.tabId !== undefined
                    ? { tabId: target.tabId, instructions }
                    : { imageBase64: target, instructions });
                return call(null, 'browser.jev', ['locate', payload]).data;
              },
            },
            end: () => { call(null, 'end', []); },
          };
          computer.getApp = computer.app;
          computer.listApps = computer.apps;
          computer.listBrowsers = computer.browsers;
          computer.listTabs = computer.tabs;
          computer.getTab = computer.tab;

          const cua = {
            pdf: computer.pdf,
            getState: () => ({ apps: computer.apps(), browsers: computer.browsers() }),
            getApp: (name, options) => {
              const app = makeApp(call(null, 'app', [name, options]).app, true);
              if (options?.emit !== false) printedValues.add(app);
              return app;
            },
            listApps: (options) => {
              const apps = call(null, 'listApps', [options]).apps.map((app) => ({
                id: app.bundleId || app.name, displayName: app.name, isRunning: app.running, protected: app.protected,
              }));
              if (options?.emit !== false) {
                write(JSON.stringify(apps));
                printedValues.add(apps);
              }
              return apps;
            },
            listBrowsers: computer.browsers,
            listTabs: (options) => computer.tabs(typeof options === 'string' ? options : options?.browser ?? options?.profile),
            getBrowser: (options) => {
              const filter = typeof options === 'string' ? options : options?.id ?? options?.profile;
              const browserId = call(null, 'browser.resolveBrowser', [filter]).data;
              return { browserId, documentation: () => 'Front Desk Chrome tab bridge. Use cua.createBrowserTab(browserId, url, { visible: false }) for background tabs.' };
            },
            createBrowserTab: (browserId, url, options) => openOrSelectTab(url || 'about:blank', {
              profile: browserId,
              foreground: options?.visible === true,
              emit: options?.emit,
            }),
            getTab: (ref, options) => openOrSelectTab(ref, {
              profile: options?.browser ?? options?.profile,
              emit: options?.emit,
            }),
          };

          // JavaScriptCore contexts have no atob, and older macOS has no Uint8Array.fromBase64.
          function decodeJPEG(base64) {
            const digits = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
            const padding = base64.endsWith('==') ? 2 : base64.endsWith('=') ? 1 : 0;
            const bytes = new Uint8Array(base64.length / 4 * 3 - padding);
            for (let i = 0, out = 0; i < base64.length; i += 4) {
              const chunk = (digits.indexOf(base64[i]) << 18) | (digits.indexOf(base64[i + 1]) << 12)
                | (Math.max(0, digits.indexOf(base64[i + 2])) << 6) | Math.max(0, digits.indexOf(base64[i + 3]));
              bytes[out++] = chunk >> 16;
              bytes[out++] = chunk >> 8;
              bytes[out++] = chunk;
            }
            return bytes;
          }

          function show(value) {
            if (typeof value === 'string') return value;
            if (value === undefined) return 'undefined';
            if (value instanceof Uint8Array) return '[Uint8Array of ' + value.length + ' bytes]';
            if (typeof value === 'object' && value !== null && elementValues.has(value)) return value.line;
            if (Array.isArray(value)) return value.length === 0 ? '[]' : value.map(show).join('\n');
            if (value instanceof Error) return value.name + ': ' + value.message;
            if (typeof value === 'function') return '[function ' + (value.name || 'anonymous') + ']';
            if (typeof value === 'symbol' || typeof value === 'bigint') return String(value);
            try {
              const json = JSON.stringify(value);
              return json === undefined ? String(value) : json;
            } catch (error) {
              return String(value);
            }
          }

          function alreadyPrinted(value) {
            if (typeof value === 'string') return printedTexts.has(value);
            return typeof value === 'object' && value !== null && printedValues.has(value);
          }

          function log(...values) {
            const kept = values.filter((value) => !alreadyPrinted(value));
            if (values.length > 0 && kept.length === 0) return;
            write(kept.map(show).join(' '));
          }

          function refuse(name) {
            return function () { call(null, 'timer', [name, codeLine(new Error().stack)]); };
          }

          const globals = {
            computer, cua, ComputerError, nodeRepl: { write: log },
            console: { log, info: log, warn: log, error: log, debug: log },
            setTimeout: refuse('setTimeout'), setInterval: refuse('setInterval'), setImmediate: refuse('setImmediate'),
          };
          for (const name of Object.keys(globals)) {
            Object.defineProperty(globalThis, name, { value: globals[name], writable: true, configurable: true });
          }

          function failure(error) {
            if (error instanceof ComputerError && failures.has(error)) {
              return { problem: failures.get(error), line: codeLine(error.stack) };
            }
            if (error instanceof Error) {
              const own = error.sourceURL === codeURL ? error.line : 0;
              return { thrown: (error.name || 'Error') + ': ' + error.message, line: codeLine(error.stack) || own || 0 };
            }
            return { thrown: typeof error === 'string' ? JSON.stringify(error) : show(error), line: 0 };
          }

          let outcome;
          return {
            // Called with the promise the rewritten code returns. Every call is synchronous, so the
            // promise has settled by the time JavaScriptCore drains its microtasks, which it does
            // when this native call returns.
            settle(promise) {
              outcome = undefined;
              Promise.resolve(promise).then(
                (value) => { outcome = { value }; },
                (error) => { outcome = { error }; });
            },
            // How the evaluation ended. Printed texts are forgotten after it: the no-duplicates rule
            // is about one call's output.
            outcome() {
              const result = outcome;
              let answer;
              if (result === undefined) {
                answer = { unsettled: true };
              } else if ('error' in result) {
                answer = { failure: failure(result.error) };
              } else {
                const value = result.value;
                let json;
                const image = imageResults.has(value);
                try {
                  if (!image) json = JSON.stringify(value);
                } catch (error) { json = undefined; }
                answer = { json, text: value === undefined || image || alreadyPrinted(value) ? undefined : show(value) };
              }
              printedTexts = new Set();
              printedValues = new WeakSet();
              return JSON.stringify(answer);
            },
            // A syntax error JavaScriptCore found that the parser let through.
            describe(error) { return JSON.stringify(failure(error)); },
          };
        })
        """#
}
