const http = require("http");
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { tests } = require("./questions");

const PORT = Number(process.env.PORT || 4173);
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "Admin@12345";
const DATA_DIR = path.join(__dirname, "data");
const DB_FILE = path.join(DATA_DIR, "db.json");
const PUBLIC_DIR = path.join(__dirname, "public");

const defaultDb = {
  pins: [],
  attempts: [],
  adminSessions: []
};

function ensureDb() {
  if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
  if (!fs.existsSync(DB_FILE)) fs.writeFileSync(DB_FILE, JSON.stringify(defaultDb, null, 2));
}

function readDb() {
  ensureDb();
  return JSON.parse(fs.readFileSync(DB_FILE, "utf8"));
}

function writeDb(db) {
  ensureDb();
  fs.writeFileSync(DB_FILE, JSON.stringify(db, null, 2));
}

function sendJson(res, status, data) {
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Cache-Control": "no-store"
  });
  res.end(JSON.stringify(data));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let body = "";
    req.on("data", chunk => {
      body += chunk;
      if (body.length > 1_000_000) {
        req.destroy();
        reject(new Error("Request too large"));
      }
    });
    req.on("end", () => {
      try {
        resolve(body ? JSON.parse(body) : {});
      } catch (error) {
        reject(error);
      }
    });
  });
}

function publicTests() {
  return tests.map(test => ({
    id: test.id,
    title: test.title,
    durationMinutes: test.durationMinutes,
    instructions: test.instructions,
    questions: shuffle(test.questions).map(question => ({
      id: question.id,
      prompt: question.prompt,
      options: question.options
    }))
  }));
}

function shuffle(items) {
  return [...items]
    .map(value => ({ value, sort: crypto.randomInt(0, 1_000_000) }))
    .sort((a, b) => a.sort - b.sort)
    .map(item => item.value);
}

function normalizeDiscScores(rawDisc) {
  const traits = ["D", "I", "S", "C"];
  const total = traits.reduce((sum, trait) => sum + rawDisc[trait], 0);
  if (!total) return { D: 25, I: 25, S: 25, C: 25 };

  const exact = traits.map(trait => ({
    trait,
    value: (rawDisc[trait] / total) * 100
  }));
  const rounded = Object.fromEntries(exact.map(item => [item.trait, Math.floor(item.value)]));
  let remainder = 100 - traits.reduce((sum, trait) => sum + rounded[trait], 0);

  exact
    .sort((a, b) => (b.value - Math.floor(b.value)) - (a.value - Math.floor(a.value)))
    .forEach(item => {
      if (remainder > 0) {
        rounded[item.trait] += 1;
        remainder -= 1;
      }
    });

  return rounded;
}

function scoreAttempt(answers) {
  const sections = {};
  const rawDisc = { D: 0, I: 0, S: 0, C: 0 };
  let objectiveCorrect = 0;
  let objectiveTotal = 0;

  for (const test of tests) {
    const section = {
      correct: 0,
      total: test.id === "disc" ? test.questions.length : test.questions.length,
      percent: 0
    };

    for (const question of test.questions) {
      const selectedAnswer = answers?.[test.id]?.[question.id];
      if (test.id === "disc") {
        if (typeof selectedAnswer === "object" && selectedAnswer !== null) {
          const mostTrait = question.traits?.[Number(selectedAnswer.most)];
          if (mostTrait) rawDisc[mostTrait] += 1;
        } else {
          const trait = question.traits?.[Number(selectedAnswer)];
          if (trait) rawDisc[trait] += 1;
        }
      } else {
        const selected = Number(selectedAnswer);
        objectiveTotal += 1;
        if (selected === question.answer) {
          section.correct += 1;
          objectiveCorrect += 1;
        }
      }
    }

    if (test.id !== "disc") {
      section.percent = Math.round((section.correct / section.total) * 100);
    }
    sections[test.id] = section;
  }

  const objectivePercent = objectiveTotal ? Math.round((objectiveCorrect / objectiveTotal) * 100) : 0;
  const disc = normalizeDiscScores(rawDisc);
  const sortedDisc = Object.entries(disc).sort((a, b) => b[1] - a[1]);
  const primaryDisc = sortedDisc[0]?.[0] || "N/A";
  const secondaryDisc = sortedDisc[1]?.[0] || "N/A";
  const salesDiscScore = disc.D + disc.I;
  const supportDiscScore = disc.S + disc.C;
  const recommendation =
    objectivePercent >= 80 && salesDiscScore > supportDiscScore
      ? "Strong Fit"
      : objectivePercent >= 65
        ? "Maybe"
        : "Needs Review";

  return {
    sections,
    objectiveCorrect,
    objectiveTotal,
    objectivePercent,
    disc,
    rawDisc,
    discTotal: 100,
    discScoringMethod: "Most Like You percentage profile",
    primaryDisc,
    secondaryDisc,
    salesDiscScore,
    supportDiscScore,
    recommendation
  };
}

function getSession(req) {
  const cookie = req.headers.cookie || "";
  const match = cookie.match(/adminSession=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : "";
}

function isAdmin(req, db) {
  const token = getSession(req);
  return db.adminSessions.some(session => session.token === token && Date.now() < session.expiresAt);
}

async function handleApi(req, res) {
  const db = readDb();

  if (req.method === "POST" && req.url === "/api/admin/login") {
    const body = await readBody(req);
    if (body.password !== ADMIN_PASSWORD) return sendJson(res, 401, { error: "Incorrect password" });
    const token = crypto.randomBytes(24).toString("hex");
    db.adminSessions.push({ token, createdAt: Date.now(), expiresAt: Date.now() + 12 * 60 * 60 * 1000 });
    writeDb(db);
    res.writeHead(200, {
      "Content-Type": "application/json",
      "Set-Cookie": `adminSession=${token}; HttpOnly; SameSite=Lax; Path=/; Max-Age=43200`,
      "Cache-Control": "no-store"
    });
    return res.end(JSON.stringify({ ok: true }));
  }

  if (req.method === "GET" && req.url === "/api/admin/summary") {
    if (!isAdmin(req, db)) return sendJson(res, 401, { error: "Admin login required" });
    return sendJson(res, 200, {
      pins: db.pins.sort((a, b) => b.createdAt - a.createdAt),
      attempts: db.attempts.sort((a, b) => b.submittedAt - a.submittedAt),
      adminPasswordHint: ADMIN_PASSWORD === "Admin@12345" ? "Default password is active. Change ADMIN_PASSWORD before real use." : ""
    });
  }

  if (req.method === "POST" && req.url === "/api/admin/pins") {
    if (!isAdmin(req, db)) return sendJson(res, 401, { error: "Admin login required" });
    const pin = String(crypto.randomInt(100000, 999999));
    const record = {
      pin,
      used: false,
      createdAt: Date.now(),
      expiresAt: Date.now() + 24 * 60 * 60 * 1000
    };
    db.pins.push(record);
    writeDb(db);
    return sendJson(res, 201, record);
  }

  if (req.method === "POST" && req.url === "/api/start") {
    const body = await readBody(req);
    const pin = String(body.pin || "").trim();
    const pinRecord = db.pins.find(item => item.pin === pin);
    if (!pinRecord) return sendJson(res, 400, { error: "Invalid PIN" });
    if (pinRecord.used) return sendJson(res, 400, { error: "This PIN was already used" });
    if (Date.now() > pinRecord.expiresAt) return sendJson(res, 400, { error: "This PIN has expired" });

    const attemptId = crypto.randomUUID();
    pinRecord.used = true;
    pinRecord.usedAt = Date.now();
    pinRecord.attemptId = attemptId;
    db.attempts.push({
      id: attemptId,
      pin,
      candidate: body.candidate,
      startedAt: Date.now(),
      submittedAt: null,
      answers: {},
      score: null,
      flags: []
    });
    writeDb(db);
    return sendJson(res, 201, { attemptId, tests: publicTests() });
  }

  if (req.method === "POST" && req.url === "/api/submit") {
    const body = await readBody(req);
    const attempt = db.attempts.find(item => item.id === body.attemptId);
    if (!attempt) return sendJson(res, 404, { error: "Attempt not found" });
    if (attempt.submittedAt) return sendJson(res, 400, { error: "Attempt already submitted" });

    attempt.answers = body.answers || {};
    attempt.flags = Array.isArray(body.flags) ? body.flags : [];
    attempt.submittedAt = Date.now();
    attempt.score = scoreAttempt(attempt.answers);
    writeDb(db);
    return sendJson(res, 200, { ok: true, score: attempt.score });
  }

  return sendJson(res, 404, { error: "Not found" });
}

function servePublic(req, res) {
  const urlPath = req.url === "/" ? "/index.html" : decodeURIComponent(req.url.split("?")[0]);
  const filePath = path.normalize(path.join(PUBLIC_DIR, urlPath));
  if (!filePath.startsWith(PUBLIC_DIR)) {
    res.writeHead(403);
    return res.end("Forbidden");
  }
  fs.readFile(filePath, (error, data) => {
    if (error) {
      res.writeHead(404);
      return res.end("Not found");
    }
    const ext = path.extname(filePath).toLowerCase();
    const types = {
      ".html": "text/html; charset=utf-8",
      ".css": "text/css; charset=utf-8",
      ".js": "application/javascript; charset=utf-8"
    };
    res.writeHead(200, { "Content-Type": types[ext] || "application/octet-stream" });
    res.end(data);
  });
}

const server = http.createServer((req, res) => {
  if (req.url.startsWith("/api/")) {
    handleApi(req, res).catch(error => sendJson(res, 500, { error: error.message }));
  } else {
    servePublic(req, res);
  }
});

ensureDb();
server.listen(PORT, "0.0.0.0", () => {
  console.log(`Sales assessment app running at http://localhost:${PORT}`);
  console.log(`Admin password: ${ADMIN_PASSWORD}`);
});
