import { test } from "node:test";
import assert from "node:assert/strict";
import { checkSecrets, findSecrets } from "../lib/secrets.mjs";

// Every credential here is fake and put together at run time, so neither
// this file nor its history trips a secret scanner.
const FAKE = "FAKEfake0123";
const fake = (length) => FAKE.repeat(Math.ceil(length / FAKE.length)).slice(0, length);
const DASHES = "-".repeat(5);
const marker = (edge, kind) => `${DASHES}${edge} ${kind}${DASHES}`;
const KEY_LINE = fake(64);
const base64url = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
const FAKE_JWT = [base64url({ alg: "HS256", typ: "JWT" }), base64url({ sub: "nobody", fake: true }), fake(43)].join(".");

const found = (text) => findSecrets(text).map(({ type, line }) => `${type}:${line}`);

function matches(name, cases) {
  test(`findSecrets finds: ${name}`, () => {
    for (const [text, expected] of cases) assert.deepEqual(found(text), [].concat(expected), text.slice(0, 120));
  });
}

function ignores(name, cases) {
  test(`findSecrets ignores: ${name}`, () => {
    for (const text of cases) assert.deepEqual(found(text), [], text.slice(0, 120));
  });
}

// --- private keys -----------------------------------------------------------

matches("private key blocks", [
  [[marker("BEGIN", "PRIVATE KEY"), KEY_LINE, KEY_LINE, marker("END", "PRIVATE KEY")].join("\n"), "private key:1"],
  [["// key", marker("BEGIN", "OPENSSH PRIVATE KEY"), KEY_LINE].join("\n"), "private key:2"],
  [[marker("BEGIN", "RSA PRIVATE KEY"), "Proc-Type: 4,ENCRYPTED", "DEK-Info: AES-128-CBC,00", "", KEY_LINE].join("\n"), "private key:1"],
  [[marker("BEGIN", "PGP PRIVATE KEY BLOCK"), "Version: Fake 1.0", "", KEY_LINE].join("\n"), "private key:1"],
  [`  "private_key": "${marker("BEGIN", "PRIVATE KEY")}\\n${KEY_LINE}\\n${marker("END", "PRIVATE KEY")}\\n",`, "private key:1"],
  [[`"${marker("BEGIN", "PRIVATE KEY")}\\n" +`, `  "${KEY_LINE}\\n" +`, `  "${marker("END", "PRIVATE KEY")}"`].join("\n"), "private key:1"],
  [[`# ${marker("BEGIN", "PRIVATE KEY")}`, `# ${KEY_LINE}`].join("\n"), "private key:1"],
  [[KEY_LINE, KEY_LINE, marker("END", "PRIVATE KEY")].join("\n"), "private key:3"],
  [[marker("BEGIN", "PRIVATE KEY"), KEY_LINE, marker("END", "PRIVATE KEY"), marker("BEGIN", "EC PRIVATE KEY"), KEY_LINE].join("\r\n"), ["private key:1", "private key:4"]],
]);

ignores("code about keys, public keys and certificates", [
  `if (text.includes("${marker("BEGIN", "PRIVATE KEY")}")) {\n  return parse(text);\n}`,
  `${marker("BEGIN", "PRIVATE KEY")}\n...\n${marker("END", "PRIVATE KEY")}`,
  [marker("BEGIN", "PUBLIC KEY"), KEY_LINE, marker("END", "PUBLIC KEY")].join("\n"),
  [marker("BEGIN", "CERTIFICATE"), KEY_LINE, marker("END", "CERTIFICATE")].join("\n"),
  `ssh-ed25519 ${KEY_LINE} me@example.org`,
]);

// --- tokens -----------------------------------------------------------------

matches("common token formats", [
  [`aws s3 ls # ${"AK" + "IA"}${"FAKE0123".repeat(2)}`, "AWS access key:1"],
  [`\n\ngit clone --token ${"gh" + "p_"}${fake(36)}`, "GitHub token:3"],
  [`${"github" + "_pat_"}${fake(60)}`, "GitHub token:1"],
  [`${"gl" + "pat-"}${fake(20)}`, "GitLab token:1"],
  [`${"xo" + "xb-"}0000000000-${fake(24)}`, "Slack token:1"],
  [`curl https://${"hooks.slack" + ".com/services/"}T0FAKE/B0FAKE/${fake(24)}`, "Slack webhook:1"],
  [`${"sk" + "_live_"}${fake(24)}`, "Stripe key:1"],
  [`${"sk-" + "ant-"}api03-${fake(80)}`, "Anthropic key:1"],
  [`${"sk-" + "proj-"}${fake(48)}`, "OpenAI key:1"],
  [`${"sk-"}${fake(48)}`, "OpenAI key:1"],
  [`${"AI" + "za"}${fake(35)}`, "Google API key:1"],
  [`${"np" + "m_"}${fake(36)}`, "npm token:1"],
  [`${"py" + "pi-"}${fake(60)}`, "PyPI token:1"],
  [`${"S" + "G."}${fake(22)}.${fake(43)}`, "SendGrid key:1"],
  [`${"h" + "f_"}${fake(34)}`, "Hugging Face token:1"],
  [`-H "Authorization: Bearer ${fake(40)}"`, "bearer token:1"],
]);

ignores("near-miss tokens", [
  `${"AK" + "IA"}IOSFODNN7EXAMPLE`,
  `${"gh" + "p_"}${"x".repeat(36)}`,
  `const prefix = "${"gh" + "p_"}";`,
  `<div class="sk-loading-indicator-with-a-long-name">`,
  `Authorization: Bearer <your-token-goes-here-please>`,
  "Authorization: Bearer ${process.env.FAKE_TOKEN_1}",
  `"id": "123e4567-e89b-12d3-a456-426614174000"`,
  `commit 9a2effa0d8953a762008ae6de44822d56e1d1234`,
  `"integrity": "sha512-${fake(86)}=="`,
]);

matches("JWTs", [[`const t = "${FAKE_JWT}";`, "JWT:1"], [FAKE_JWT.split(".").slice(0, 2).join("."), "JWT:1"], [`Bearer ${FAKE_JWT}`, "JWT:1"]]);

ignores("JWT-shaped text whose header is not one", [
  `eyJhbGciOi.${fake(20)}.${fake(20)}`,
]);

// --- connection strings -----------------------------------------------------

matches("passwords in connection strings", [
  [`postgres://app:${FAKE}@db.internal:5432/app`, "password in a URL:1"],
  [`redis://:${FAKE}@cache:6379`, "password in a URL:1"],
  // A password equal to the user name is still a password.
  ["postgres://postgres:postgres@localhost/dev", "password in a URL:1"],
  [`"Server=db;User Id=app;Password=${FAKE};"`, "password in a connection string:1"],
  [`"Server=db;User ID=app;Password=FAKE(x)!;"`, "password in a connection string:1"],
  [`dsn = "host=db user=app password=${FAKE}"`, "password in a connection string:1"],
  [`"AccountName=fake;AccountKey=${fake(40)}==;EndpointSuffix=core"`, "password in a connection string:1"],
  [`jdbc:mysql://db/app?user=app&password=${FAKE}`, "password in a connection string:1"],
  [`mysql --user=app --password=${FAKE}`, "password in a connection string:1"],
]);

ignores("connection strings without a real password", [
  "postgres://app:${DB_PASSWORD}@db/app",
  "postgres://app:$DB_PASSWORD@db/app",
  "postgres://user:password@localhost/db",
  "postgres://app:<password>@db/app",
  "https://example.com:8080/path?at=me@example.com",
  "git@github.com:someone/project.git",
  `"host=%s user=%s password=%s"`,
  `f"host={host} password={password}"`,
  "a=b;password=getPassword(c)",
]);

// --- assignments ------------------------------------------------------------

matches("secret-looking assignments", [
  [`password = "hunter22"`, "password:1"],
  [`const dbPassword = 'hunter22';`, "password:1"],
  [`{"user": "me", "password": "hunter22"}`, "password:1"],
  [`connect(user="me", password="hunter22")`, "password:1"],
  [`let password: &str = "hunter22";`, "password:1"],
  [`$passphrase = "correct-horse"`, "password:1"],
  [`"passwd" => "hunter22"`, "password:1"],
  [`password := "hunter22"`, "password:1"],
  [`DB_PASS=hunter2222`, "password:1"],
  [`export DB_PASSWORD=hunter2222 # local`, "password:1"],
  [`spring.datasource.password=hunter2222`, "password:1"],
  [`  password: hunter2222`, "password:1"],
  [`SECRET_KEY = "${fake(24)}"`, "secret value:1"],
  [`SECRET_KEY_BASE=${fake(64)}`, "secret value:1"],
  [`ENCRYPTION_KEY: "${fake(32)}"`, "secret value:1"],
  [`config["api_key"] = "${fake(32)}"`, "secret value:1"],
  [`apiKey: "${fake(32)}",`, "secret value:1"],
  [`clientSecret: '${fake(32)}'`, "secret value:1"],
  [`API_TOKEN=${fake(20)}`, "secret value:1"],
  [`STRIPE_KEY=${fake(32)}`, "secret value:1"],
  [`SERVICE_ROLE_KEY="sb_${fake(32)}"`, "secret value:1"],
  [`const MAPS_KEY = "${fake(32)}";`, "secret value:1"],
  [`DB_PASSWORD=p@ss#word`, "password:1"],
  [`DB_PASSWORD=correcthorse`, "password:1"],
  [`PGPASSWORD=hunter2222 psql -h db`, "password:1"],
  ...["API_KEY_PROD", "STRIPE_KEY_LIVE", "STRIPE_PUBLIC_KEY", "OPENAI", "KEY", "SERVICE_ROLE", "stripe_key", "stripeKey", "my-key"].flatMap((name) => [
    [`${name}=${fake(32)}`, "secret value:1"],
    [`${name}: "${fake(32)}"`, "secret value:1"],
  ]),
  [`STRIPE_KEY=FakeOnlyLettersInThisOne`, "secret value:1"],
  [`SERVICE=${"fa0ce1de".repeat(4)}`, "secret value:1"],
  ["FaKe0fAkE1".repeat(4), "possible key:1"],
  [`${base64url({ name: "not a JWT" })}.${fake(20)}.${fake(20)}`, "possible key:1"],
  // A whole .env file: every key is found, nothing else is.
  [
    [
      "# Local settings",
      "APP_HOST=localhost:3000",
      "PUBLIC_SERVICE_URL=http://127.0.0.1:8080",
      `PUBLIC_ANON_KEY=${FAKE_JWT}`,
      "# Same as PUSH_PUBLIC_KEY on the server",
      `PUSH_PUBLIC_KEY=B${fake(86)}`,
      `ANALYTICS_KEY=abc_${"FakeKeyWithNoDigitsInIt".repeat(2)}`,
      "ANALYTICS_HOST=https://stats.example.org",
      "UNSET_PUBLIC_KEY=",
    ].join("\n"),
    ["JWT:4", "secret value:6", "secret value:7"],
  ],
  [`curl -H 'x-thing: ${"FaKe0fAkE1".repeat(3)}'`, "possible key:1"],
  [`FIRST_KEY=${fake(24)}\nSECOND_KEY=${fake(28)}`, ["secret value:1", "secret value:2"]],
  [`AWS_SECRET_ACCESS_KEY=${fake(20)}/${fake(19)}`, "secret value:1"],
]);

ignores("harmless assignments", [
  `token = "identifier"`,
  `nextToken: "abc"`,
  `password: "Password"`,
  `password: "password"`,
  `password: "Enter your password"`,
  `db_password = "db-password"`,
  `tokenType: "access_token_type_1"`,
  `TOKEN_URL = "https://auth.internal/oauth2/token"`,
  `secret: "https://vault.internal/v1/secret"`,
  `maxTokens: 4096`,
  `password: string;`,
  `passwordField = "input-password-2"`,
  `password = os.environ["DB_PASSWORD"]`,
  `const password = process.env.DB_PASSWORD;`,
  `const token = await getToken(session2);`,
  `token = config.auth2.token1`,
  `password: \${DB_PASSWORD_1}`,
  `password: "{{ vault_password_1 }}"`,
  `password: "changeme"`,
  `api_key = "your_api_key_here_1"`,
  `api_key = "xxxxxxxxxxxxxxxx1"`,
  `password: "********"`,
  `if (password === "hunter22") {}`,
  `PWD=/home/someone1/project`,
  `CACHE_KEY="user-profile-12345"`,
  `GIT_COMMIT=${"fa0ce1de".repeat(5)}`,
  `INSTANCE_ID=fa0ce1de-0000-4000-8000-fa0ce1de0000`,
  `"integrity": "sha512-${"FaKe0fAkE1".repeat(8)}=="`,
  `import { convertUtf8ToBase64StringWithPadding } from "x";`,
  `SSH_KEY=/home/someone/.ssh/id_ed25519_0123456789`,
  "API_TOKEN=$(pass show api-token-1)",
  "DB_PASSWORD=$1",
  `NODE_ENV=production`,
  `cacheKey = "user-profile-12345"`,
  `compass = "north-by-northwest"`,
]);

// --- the result itself ------------------------------------------------------

test("findSecrets: a finding holds only a type and a line, never the value", () => {
  const token = `${"gh" + "p_"}${fake(36)}`;
  const findings = findSecrets(`a\npassword = "hunter22"\nx = "${token}"`);
  assert.deepEqual(findings, [{ type: "password", line: 2 }, { type: "GitHub token", line: 3 }]);
  assert.doesNotMatch(JSON.stringify(findings), new RegExp(`hunter22|${token}`));
});

test("findSecrets: overlapping rules report once; separate secrets on a line are all reported", () => {
  const token = `${"gh" + "p_"}${fake(36)}`;
  assert.deepEqual(found(`API_TOKEN="${token}"`), ["GitHub token:1"]);
  assert.deepEqual(found(`API_TOKEN="${token}" password="hunter22"`).sort(), ["GitHub token:1", "password:1"]);
  assert.deepEqual(found(`password="hunter22" password="hunter33"`), ["password:1"]);
});

test("findSecrets: no text, plain text and Windows line endings", () => {
  assert.deepEqual(findSecrets(""), []);
  assert.deepEqual(findSecrets("const a = 1;\n\nreturn a;"), []);
  assert.deepEqual(found("a\r\nDB_PASSWORD=hunter2222\r\nb"), ["password:2"]);
});

test("checkSecrets: the summary lists three findings, counts the rest and says whether they are hidden", () => {
  assert.deepEqual(checkSecrets("a = 1"), { ok: true, hidden: false, findings: [], summary: "", ranges: new Map() });
  const one = `password = "hunter22"`;
  assert.equal(checkSecrets(one).summary, "1 possible secret hidden: password (line 1)");
  assert.equal(checkSecrets(one).hidden, true);
  const shown = checkSecrets(one, { show: true });
  assert.equal(shown.summary, "1 possible secret visible: password (line 1)");
  assert.equal(shown.hidden, false);
  assert.equal(shown.ranges.size, 0);
  const five = Array(5).fill(one).join("\n");
  assert.equal(checkSecrets(five).summary, "5 possible secrets hidden: password (line 1), password (line 2), password (line 3), +2 more");
});

test("checkSecrets: a scan that fails is reported as not run, without its error", () => {
  const result = checkSecrets("a", {
    scan: () => {
      throw new Error("hunter22");
    },
  });
  assert.equal(result.ok, false);
  assert.deepEqual(result.findings, []);
  assert.match(result.summary, /could not run/);
  assert.doesNotMatch(JSON.stringify(result), /hunter22/);
});

test("findSecrets: a megabyte on one line stays fast, whatever it repeats", () => {
  const units = [
    "a", "a ", "-", "\\", "\"", "\\\"", "eyJ", "eyJ.", "eyJaaaaa.", "://a:", "://a:a", "a://", "-----BEGIN ", marker("BEGIN", "PRIVATE KEY"),
    "password", "password ", "password=", "password=aaaa ", "a=b;password=aaaa1;", "password:\"", "password = \"a\\", "a:a:", "a : a ", "token=\"aaaaaaaaaaa1\" ",
    "Bearer ", "sk-", "SG.", "gh" + "p_", " ", "$", "A_", "A=", "A_KEY=", "A_KEY=aaaaaaaaaaaaaaa1 ", "aA1bB2cC3dD4eE5fF6gG7hH8 ", "aB", KEY_LINE, "x=",
  ];
  for (const unit of units) {
    const line = unit.repeat(Math.ceil(1_000_000 / unit.length));
    // CPU time: other tests running alongside must not count against it.
    const start = process.cpuUsage();
    findSecrets(line);
    const elapsed = process.cpuUsage(start).user / 1000;
    assert.ok(elapsed < 1000, `${JSON.stringify(unit)} repeated took ${Math.round(elapsed)} ms`);
  }
});
