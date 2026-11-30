#!/usr/bin/env python3
"""Read-only request-contract audit against a local official Misskey git checkout."""

import argparse
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PIN = 'dd7b4905d715d2587fa2f2cb6a88ecac8878ef0d'  # Misskey 2026.11.0
API = 'packages/backend/src/server/api/'
NETWORK = 'Foundation/Source/Sources/Network/'
SOURCES = 'Foundation/Source/Sources/'
TESTS = 'Foundation/Source/Tests/SourceTest/Tests/'


class CoverageError(Exception):
    pass


def check(condition, message):
    if not condition:
        raise CoverageError(message)


def git(repo, *args):
    return subprocess.run(['git', '-C', str(repo), *args], check=True,
                          stdout=subprocess.PIPE, text=True).stdout


# Tokenize only the declarative syntax inspected here. Treat strings/comments/regex
# literals as indivisible, so braces in descriptions and patterns do not become syntax.
LEX = re.compile(r'''//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|/(?:\\.|\[(?:\\.|[^\]\\])*\]|[^/\n\\\[])+/[a-z]*|[\w$]+|[^\s]''')


def lex(text):
    return [m.group() for m in LEX.finditer(text) if not m.group().startswith(('//', '/*'))]


def literal(tokens):
    check(len(tokens) == 1 and tokens[0][0] in "\"'", f'expected string literal: {tokens}')
    return tokens[0][1:-1]


def split_top(tokens, separator=','):
    stack, start, result = [], 0, []
    for i, token in enumerate(tokens):
        if token in ('{', '[', '('):
            stack.append({'{': '}', '[': ']', '(': ')'}[token])
        elif token in ('}', ']', ')'):
            check(stack and token == stack.pop(), f'unbalanced {token}')
        elif token == separator and not stack:
            result.append(tokens[start:i])
            start = i + 1
    check(not stack, f'unclosed {stack}')
    if start < len(tokens):
        result.append(tokens[start:])
    return result


def block(text, opener='{'):
    tokens = lex(text)
    check(tokens and tokens[0] == opener, f'expected opening {opener}: {text[:65]}')
    closer = {'{': '}', '[': ']'}[opener]
    depth = 0
    for i, token in enumerate(tokens):
        depth += (token == opener) - (token == closer)
        if depth == 0:
            return tokens[:i + 1]
    raise CoverageError(f'unclosed {opener}: {text[:65]}')


def obj(tokens, opener='{'):
    check(tokens[0] == opener and tokens[-1] == {'{': '}', '[': ']'}[opener], f'not an object: {tokens[:12]}')
    result = {}
    for part in split_top(tokens[1:-1]):
        check(len(part) >= 3 and part[1] == ':', f'unsupported member: {part[:12]}')
        key = part[0].strip("\"'")
        check(key not in result, f'duplicate member: {key}')
        result[key] = part[2:]
    return result


def array(tokens):
    check(tokens[0] == '[' and tokens[-1] == ']', f'expected array: {tokens[:12]}')
    return split_top(tokens[1:-1])


def declaration(text, name, opener='{'):
    match = re.search(rf'\b(?:export\s+)?const\s+{re.escape(name)}\s*=\s*', text)
    check(match is not None, f'cannot locate {name}')
    return block(text[match.end():], opener)


@dataclass
class Parameter:
    type: str | None = None
    enum: set | None = None
    nullable: bool = False


def schema(node, params, prefix=''):
    """Return alternatives of unconditional required keys; record allowed fields."""
    rules = [set()]
    if 'required' in node:
        rules = [{prefix + literal(x) for x in array(node['required'])}]
    for key, tokens in obj(node.get('properties', ['{', '}'])).items():
        name, spec = prefix + key, obj(tokens)
        allowed = Parameter(literal(spec['type']) if 'type' in spec else None,
                            {literal(x) if x[0][0] in "\"'" else ''.join(x)
                             for x in array(spec['enum'])} if 'enum' in spec else None,
                            spec.get('nullable') == ['true'])
        check(name not in params or params[name] == allowed, f'ambiguous schema for {name}')
        params[name] = allowed
        if 'properties' in spec:
            # Nested required fields apply only if the containing object is sent.
            schema(spec, params, name + '.')
    for combinator in ('allOf', 'anyOf', 'oneOf'):
        if combinator not in node:
            continue
        arms = [schema(obj(x), params, prefix) for x in array(node[combinator])]
        if combinator != 'allOf':
            arms = [[item for arm in arms for item in arm]]
        for arm in arms:
            rules = [base | next_rule for base in rules for next_rule in arm]
    return rules


@dataclass
class Site:
    path: str
    line: int
    fields: dict
    implementation: str
    access: str = 'app'


def swift_object(text):
    return obj(block(text, '['), '[')


def search_payload(code):
    """Parse the Search helper's inline and locally assembled dictionary arguments."""
    header = re.match(r'[^{}]+', code)
    tokens = block(code[header.end():])[1:-1]
    fields = defaultdict(list)

    def take(prefix):
        nonlocal tokens
        check(tokens[:len(prefix)] == prefix, f'expected Search syntax: {" ".join(prefix)}')
        tokens = tokens[len(prefix):]

    def field_name(token):
        check(re.fullmatch(r'"\w+"', token), f'expected literal Search field name: {token}')
        return token[1:-1]

    def dictionary():
        node = block(' '.join(tokens), '[')
        for part in split_top(node[1:-1]):
            check(len(part) == 3 and part[1] == ':' and re.fullmatch(r'\w+', part[2]),
                  f'unsupported Search dictionary entry: {part}')
            key = field_name(part[0])
            check(key not in fields, f'duplicate Search dictionary key {key}')
            fields[key].append(part[2:])
        take(node)

    local = tokens[:1] == ['var']
    if local:
        take(lex('var body: [String: Any] ='))
        dictionary()
        while tokens[:2] == ['if', 'let']:
            check('{' in tokens, 'missing Search optional body block')
            start = tokens.index('{')
            name = tokens[2]
            check(start >= 3 and tokens[3] in (',', '{') and re.fullmatch(r'\w+', name)
                  and 'body' not in tokens[:start], 'unsupported Search body condition')
            take(tokens[:start])
            take(lex('{ body['))
            check(tokens, 'missing Search field name')
            key = field_name(tokens[0])
            take([tokens[0], ']', '=', name, '}'])
            fields[key].append([name])

    take(lex('let data = try await searchData(target: .'))
    check(tokens and re.fullmatch(r'\w+', tokens[0]), 'expected literal Search target')
    case = tokens[0]
    take([case, ',', 'body', ':'])
    if local:
        take(['body'])
    else:
        dictionary()
    take([')'])
    check('body' not in tokens and 'searchData' not in tokens, 'unparsed Search payload use')
    return case, dict(fields)


def check_search_helper(code):
    # Only accept the reviewed forwarding shape: request from target, then merge body.
    code = code.lstrip()
    signature = 'private func searchData(target: RequestTarget, body: [String: Any]) async throws -> Data '
    check(code.startswith(signature), 'Search helper signature changed')
    tokens = block(code[len(signature):])
    send = lex('try await session.data(for: payload)')
    forwarding = lex('return makeAPIRequest(for: target) } try Task.checkCancellation() '
                     'var payload = request injectBodyForPost(for: &payload, with: body)')
    check(tokens.count('makeAPIRequest') == tokens.count('injectBodyForPost') == tokens.count('body') == 1
          and tokens.count('payload') == 3
          and all(any(tokens[i:i + len(pattern)] == pattern for i in range(len(tokens)))
                  for pattern in (forwarding, send)),
          'Search helper request forwarding changed')


def get_client(repo):
    table = (repo / (NETWORK + 'Network.swift')).read_text()
    route_pattern = r'\.(\w+):\s*\.init\(path:\s*"([^"]+)",\s*method:\s*\.(\w+)\)'
    routes = {case: (path.lstrip('/'), method.upper()) for case, path, method in re.findall(route_pattern, table)}
    check(len(routes) == len(re.findall(r'\w+:\s*\.init\(path:', table)), 'unparsed endpoint table entry')
    check(re.search(r'injectBodyForPost\(for: &request, with: \["i": credential\]\)', table), 'JSON authentication carrier changed')
    sites = defaultdict(list)
    standard_cases = set()
    search_helper = False
    search_calls = 0
    for file in sorted((repo / (NETWORK + 'Request')).glob('*.swift')):
        path, text = str(file.relative_to(repo)), file.read_text()
        funcs = list(re.finditer(r'(?m)^    (?:(?:internal|private) )?func (\w+)\(', text))
        all_prepares = sum(1 for _ in re.finditer(r'\bprepareRequest\s*\(', text))
        all_injections = sum(1 for _ in re.finditer(r'\binjectBodyForPost\s*\(', text))
        helper_uses = len(re.findall(r'\bsearchData\s*\(', text))
        factory_uses = len(re.findall(r'\bmakeAPIRequest\s*\(', text))
        for index, func in enumerate(funcs):
            code = text[func.start():funcs[index + 1].start() if index + 1 < len(funcs) else len(text)]
            line = text.count('\n', 0, func.start()) + 1
            if re.search(r'\bsearchData\s*\(', code):
                try:
                    check(not re.search(r'\bprepareRequest\s*\(', code), 'mixed Search request construction')
                    if func.group(1) == 'searchData':
                        check(not search_helper, 'repeated Search helper')
                        check_search_helper(code)
                        all_injections -= 1
                        factory_uses -= 1
                        search_helper = True
                    else:
                        case, fields = search_payload(code)
                        search_calls += 1
                        check(case in routes, f'unknown Search target {case}')
                        sites[case].append(Site(path, line, fields, code))
                    helper_uses -= 1
                except CoverageError as error:
                    raise CoverageError(f'{path}:{line}: {error}') from error
                continue
            cases = re.findall(r'prepareRequest\(for: \.(\w+)\)', code)
            all_prepares -= len(cases)
            injections = list(re.finditer(r'injectBodyForPost\(for: &request, with: ', code))
            all_injections -= len(injections)
            if not cases:
                check(not injections, f'{path}:{func.group(1)}: no route for body injection')
                continue
            fields = defaultdict(list)
            for match in injections:
                expr = code[match.end():]
                if expr.startswith('['):
                    for key, value in swift_object(expr).items():
                        fields[key].append(value)
                elif cases == ['notes_create'] and expr.startswith('postObject)'):
                    post = (repo / (SOURCES + 'NetworkModule/Module+Post.swift')).read_text()
                    scopes = re.split(r'public struct Poll:', post, maxsplit=1)
                    check(len(scopes) == 2 and 'encoder.encode(post)' in code, 'notes/create payload source changed')
                    for prefix, source in zip(('', 'poll.'), scopes):
                        declarations = re.findall(r'(?m)^\s*(?:@(\w+) )?public var (\w+): (\[?\w+\]?)(\?)?', source)
                        check(len(declarations) == source.count('public var '), 'unparsed NMPost property')
                        for wrapper, name, typ, optional in declarations:
                            fields[prefix + name].append(['$type', typ])
                            if wrapper and optional:
                                check(wrapper == 'LossyOptional', f'unknown encoding wrapper {wrapper}')
                                fields[prefix + name].append(['$possible-null'])
                    for key, value in re.findall(r'postObject\["([^"]+)"\] = (\w+)', code):
                        fields[key].append([value])
                else:
                    raise CoverageError(f'{path}:{func.group(1)}: unrecognized body injection')
            for key in re.findall(r'Content-Disposition: form-data; name="([^"]+)"', code):
                check(cases == ['drive_files_create'], f'{path}: unknown multipart carrier')
                fields[key].append(['$multipart'])
            for case in dict.fromkeys(cases):
                check(case in routes and case not in standard_cases, f'unknown or repeated standard target {case}')
                standard_cases.add(case)
                access = 'test' if case == 'following_requests_reject' else 'app'
                sites[case].append(Site(path, line, dict(fields), code, access))
        check(all_prepares == all_injections == helper_uses == factory_uses == 0, f'{path}: unparsed request construction')
    check(not search_calls or search_helper, 'Search helper not found')
    check(set(routes) - set(sites) == {'account_i'}, f'unreviewed mapped targets: {set(routes) - set(sites)}')
    return routes, sites


def swift_type(value, code):
    if value[0] == '$type':
        name = value[1]
    elif value[0] == '$possible-null':
        return 'null'
    elif value[0] == '$multipart':
        return 'string'
    elif value[0] == 'String' or value[0].startswith('"') or value[-2:] == ['.', 'rawValue']:
        return 'string'
    elif value[0] == 'Int' or value[0].isdigit():
        return 'integer'
    elif value in (['true'], ['false']):
        return 'boolean'
    else:
        # The injection can use an argument's local name (including two-name labels).
        match = re.search(rf'\b{re.escape(value[-1])}:\s*(\[?\w+\]?)', code.split(') ->', 1)[0])
        if not match:
            match = re.search(rf'\bvar {re.escape(value[0])}:\s*(\[?\w+\]?)', code)
        check(match is not None, f'unknown Swift type for {value}')
        name = match[1]
    if name.startswith('['):
        return 'array'
    mapped = {'Int': 'integer', 'Bool': 'boolean', 'String': 'string', 'Poll': 'object'}
    check(name in mapped, f'unsupported Swift type {name}')
    return mapped[name]


def scopes_from_swift(text):
    match = re.search(r'private let requestPermission\s*=\s*', text)
    check(match, 'could not locate MiAuth permission list')
    return {literal(item) for item in array(block(text[match.end():], '['))}


def add_auth_routes(repo, upstream):
    """Special direct calls bypass Network; fail closed if their source shape changes."""
    login_path = SOURCES + 'Source/LoginChallenge/LoginChallenge.swift'
    login = (repo / login_path).read_text()
    api_path = API + 'ApiServerService.ts'
    api = upstream(api_path)
    page_path = 'packages/frontend/src/router.definition.ts'
    page = upstream(page_path)
    check(re.search(r'path:\s*[\'"]\/miauth/:session[\'"]', page), 'upstream Miauth frontend route missing')
    check(login.count('.appendingPathComponent("miauth")') == 2 and re.search(r'checkerRequest.httpMethod = "POST"', login)
          and 'checkerRequest.httpBody = "{}"' in login and '.init(name: "permission", value: requestPermission)' in login,
          'unrecognized client MiAuth route/payload')
    check(re.search(r"\bfastify\.post[^>]+>\('/miauth/:session/check'", api, re.S), 'upstream MiAuth check missing')
    print(f'GET  /miauth/:session [app] query=permission; upstream {page_path}')
    print(f'POST /api/miauth/:session/check [app] JSON={{}}; upstream {api_path}')
    check('request.body' not in api.split("('/miauth/:session/check'", 1)[1].split('fastify.', 1)[0], 'MiAuth check now reads a body; review needed')
    signin = re.search(r"fastify\.post<\{\s*Body:\s*(\{[^}]+\})[^>]*>\('/signin-flow'", api)
    check(signin, 'upstream signin-flow route/body missing')
    signin_args = dict(re.findall(r'(?m)^\s*(\w+)(\??):', signin[1]))
    check(set(k for k, optional in signin_args.items() if not optional) == {'username'} and 'password' in signin_args,
          'upstream signin-flow body changed')
    t_login = (repo / (TESTS + 'Login.swift')).read_text()
    t_user = (repo / (TESTS + 'User.swift')).read_text()
    for source in (repo / TESTS).glob('*.swift'):
        check(source.name in {'Login.swift', 'User.swift'} or 'requestAndWait(' not in source.read_text(),
              f'unreviewed direct XCTest calls in {source.name}')
    login_calls = re.findall(r'requestAndWait\(\s*url: "[^\n"]+/api/([^"\n]+)"', t_login)
    check(login_calls == ['signin-flow', 'miauth/gen-token'] and t_login.count('requestAndWait(') == 2,
          'unreviewed XCTest login requests')
    check(t_user.count('requestAndWait(') == 2 and '.appendingPathComponent("signin-flow")' in t_user
          and '.appendingPathComponent("abuse-user-reports")' in t_user, 'unreviewed XCTest user requests')
    payloads = re.findall(r'JSONSerialization\.data\(withJSONObject:\s*(\[[^\]]+\])', t_login, re.S)
    check(len(payloads) == 2 and set(swift_object(payloads[0])) == {'username', 'password'}
          and re.search(r'\{"username":"[^\n]+","password":"[^\n]+"\}', t_user), 'XCTest signin payload changed')
    check(re.search(r'\{\\"i\\":\\"[^\n]+\\"\}', t_user), 'XCTest admin payload changed')
    print(f'POST /api/signin-flow [test] JSON=username,password; upstream {api_path}')
    return scopes_from_swift(login), {
        'miauth/gen-token': Site(TESTS + 'Login.swift', 100, dict((k, [v]) for k, v in swift_object(payloads[1]).items()),
                                 'func test(requestSession: String, permission: [String], firstToken: String) -> Void', 'test'),
        'admin/abuse-user-reports': Site(TESTS + 'User.swift', 300, {'i': [['$type', 'String']]}, '', 'test'),
    }


def run(args):
    repo, server = args.kimis.resolve(), args.upstream.resolve()
    check(re.fullmatch(r'[0-9a-f]{40}', args.commit), '--commit must be the full commit hash')
    commit = git(server, 'rev-parse', f'{args.commit}^{{commit}}').strip()
    check(commit == args.commit, '--commit must be the full commit hash')
    check(git(server, 'rev-parse', 'HEAD').strip() == commit, f'upstream HEAD must be {commit}')
    # Read Git objects, not dirty worktree files. Do not import or execute TS.
    upstream = lambda path: git(server, 'show', f'{commit}:{path}')
    routes, sites = get_client(repo)
    print(f'Misskey commit {commit}\n')
    scopes, extra = add_auth_routes(repo, upstream)
    upstream_scopes = {literal(item) for item in array(declaration(upstream('packages/misskey-js/src/consts.ts'), 'permissions', '['))}
    print('Requested scopes not in official permission list:', ', '.join(sorted(scopes - upstream_scopes)) or 'none')
    issues, used = [], set()
    mapped = {routes[case] for case in sites}
    check(len(mapped) == len(sites), 'duplicate route/method in endpoint map')
    check(not any((route, 'POST') in mapped for route in extra), 'direct request duplicates a mapped endpoint')
    table = [(routes[case], site) for case, calls in sites.items() for site in calls]
    table.extend(((route, 'POST'), site) for route, site in extra.items())
    for (route, method), site in sorted(table, key=lambda row: (row[0], row[1].path, row[1].line)):
        file = API + f'endpoints/{route}.ts'
        link = f'https://github.com/misskey-dev/misskey/blob/{commit}/{file}'
        try:
            text = upstream(file)
        except subprocess.CalledProcessError:
            issues.append(f'{site.path}:{site.line}: endpoint source missing at {link}')
            continue
        try:
            meta = obj(declaration(text, 'meta'))
            tokens = declaration(text, 'paramDef')
            if 'birthdaySchema' in tokens:
                check(route == 'users/following' and tokens.count('birthdaySchema') == 1
                      and "import { birthdaySchema } from '@/models/User.js'" in text,
                      'unrecognized birthdaySchema spread')
                index = tokens.index('birthdaySchema')
                check(tokens[index - 3:index] == ['.', '.', '.'], 'unsupported birthdaySchema reference')
                birthday = declaration(upstream('packages/backend/src/models/User.ts'), 'birthdaySchema')
                tokens[index - 3:index + 1] = birthday[1:-1]
            node = obj(tokens)
            params = {}
            required = schema(node, params)
            scope = literal(meta['kind']) if 'kind' in meta else None
            credential = ''.join(meta.get('requireCredential', ['unset']))
            role = ','.join(k.removeprefix('require') for k in ('requireAdmin', 'requireModerator') if meta.get(k) == ['true'])
            policy = literal(meta['requiredRolePolicy']) if 'requiredRolePolicy' in meta else None
            declarations = ' OR '.join('+'.join(sorted(r)) or 'none' for r in required)
            errors = ','.join(literal(obj(value)['code']) for value in obj(meta['errors']).values()) if 'errors' in meta else 'none declared'
            response = ' '.join(meta.get('res', ['not declared']))
            if len(response) > 180:
                response = response[:177] + '...'
            print(f'{method:4} /api/{route} [{site.access}] credential={credential} scope={scope or "none"}'
                  f'{" role=" + role if role else ""}{" rolePolicy=" + policy if policy else ""} required={declarations}')
            print(f'     sent={",".join(sorted(site.fields)) or "none"}; response={response}; errors={errors}')
            print(f'     unsent schema fields={",".join(sorted(set(params) - set(site.fields))) or "none"}')
            print(f'     {site.path}:{site.line} → {link}')
            if scope and site.access == 'app':
                used.add(scope)
                if scope not in scopes:
                    issues.append(f'{link}: missing MiAuth grant {scope}')
            if method != 'POST' and not (method == 'GET' and meta.get('allowGet') == ['true']):
                issues.append(f'{link}: unsupported method {method}')
            fields = set(site.fields) - {'i'}
            if meta.get('requireFile') == ['true']:
                if 'file' not in fields:
                    issues.append(f'{link}: required multipart file is missing')
                fields.discard('file')
            if not any(keys <= fields for keys in required):
                issues.append(f'{link}: no accepted required-field alternative in client fields')
            for key in sorted(fields):
                src = f'{site.path}:{site.line} /api/{route} {key}'
                if key not in params:
                    issues.append(f'{src}: not declared in upstream paramDef')
                    continue
                param = params[key]
                actual = {swift_type(value, site.implementation) for value in site.fields[key]}
                accepted = {param.type} | ({'null'} if param.nullable else set())
                if param.type and actual - accepted:
                    issues.append(f'{src}: Swift sends {", ".join(sorted(actual))}; schema accepts {", ".join(sorted(accepted))}')
                if param.enum is not None:
                    for value in site.fields[key]:
                        if value[-2:] == ['.', 'rawValue']:
                            member = re.search(rf'\b{re.escape(value[0])}:\s*(\w+)', site.implementation)
                            check(member, f'unable to resolve enum type for {value}')
                            swift = (repo / site.path).read_text()
                            enum = re.search(rf'enum {member[1]}: String(?:,\s*\w+)*\s*\{{([^}}]+)\}}', swift)
                            check(enum, f'unable to locate enum {member[1]}')
                            values = {raw or name for name, raw in re.findall(r'\bcase\s+(\w+)(?:\s*=\s*"([^"]+)")?', enum[1])}
                            check(values, f'no enum cases for {member[1]}')
                            diff = values - param.enum
                            if diff:
                                issues.append(f'{src}: client enum values not accepted: {", ".join(sorted(diff))}')
        except CoverageError as error:
            raise CoverageError(f'/api/{route}: {error}') from error
    print(f'\nCoverage: {sum(map(len, sites.values()))} mapped call sites across {len(sites)} endpoints, '
          f'{len(extra) + 3} direct routes, 1 unused table entry (/api/i).')
    print('App endpoint scopes:', ', '.join(sorted(used)))
    print('Requested but not needed by mapped app endpoints:', ', '.join(sorted(scopes - used)) or 'none')
    print('\nRequest schema findings:')
    for issue in issues:
        print(f'- {issue}')
    if not issues:
        print('None in checked properties.')
    return 1 if issues else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        'Default pin: Misskey 2026.11.0. Checks mapped endpoints and current direct MiAuth/test routes, '
        'top-level and known nested payload keys/types, top-level required key alternatives, '
        'directly represented Swift enums, and scopes. Required coverage is syntactic, not branch-sensitive. Not a compiler, validator, or response/behavior audit; '
        'confirm conditional constraints, ranges, response fidelity, cursor domains, and role behavior separately. '
        'Exit 0=no checked mismatches, 1=findings, 2=coverage/input error.'))
    parser.add_argument('upstream', type=Path, help='official Misskey checkout at the exact commit')
    parser.add_argument('--commit', default=PIN, help='override the full upstream commit hash')
    parser.add_argument('--kimis', type=Path, default=ROOT, help='Kimis source tree (defaults to script repository)')
    try:
        return run(parser.parse_args())
    except (CoverageError, OSError, subprocess.CalledProcessError) as error:
        print(f'Coverage/input error: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
