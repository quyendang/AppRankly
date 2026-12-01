const { randomUUID } = require("node:crypto");
const { getSettings } = require("../config");
const keywords = require("./keywords");
const { checkRankPair } = require("./rankTracker");

const jobs = new Map();
const active = new Map();
const retentionMs = 3600000;

function snapshot(app, countries) {
  const rows = keywords.terms(app).map(({ id, term }) => ({ id, term, ranks: {}, checkedAt: null }));
  const byId = new Map(rows.map(row => [row.id, row]));
  for (const country of countries) {
    for (const { id, term, addedAt, source, ...rank } of keywords.list(app, country)) {
      const row = byId.get(id);
      row.ranks[country] = rank;
      if (rank.checkedAt && (!row.checkedAt || rank.checkedAt > row.checkedAt)) row.checkedAt = rank.checkedAt;
    }
  }
  return rows;
}

function selectedKeywords(rows, countries) {
  return rows.map(row => {
    let missing = false, oldest = null;
    for (const country of countries) {
      const { attemptedAt, checkedAt } = row.ranks[country];
      const last = !checkedAt || (attemptedAt && attemptedAt > checkedAt) ? attemptedAt : checkedAt;
      if (!last) missing = true;
      else if (!oldest || last < oldest) oldest = last;
    }
    return { id: row.id, term: row.term, missing, oldest: oldest || "" };
  }).sort((a, b) => Number(b.missing) - Number(a.missing) || a.oldest.localeCompare(b.oldest) || a.id - b.id).slice(0, 20);
}

function overview(app) {
  const countries = getSettings().rankCountries;
  const job = active.get(app.id);
  return { markets: countries.map(keywords.market), keywords: snapshot(app, countries), activeJob: job?.status ?? null };
}

function start(app) {
  const existing = active.get(app.id);
  if (existing) return existing;
  for (const [id, job] of jobs) {
    if (job.finishedAt && Date.now() - job.finishedAt >= retentionMs) jobs.delete(id);
  }
  if (jobs.size >= 128) {
    const finished = [...jobs.values()].find(job => job.finishedAt);
    if (!finished) throw new Error("RANK_CHECK_BUSY");
    jobs.delete(finished.status.id);
  }
  const countries = getSettings().rankCountries;
  const selected = selectedKeywords(snapshot(app, countries), countries);
  const pairs = selected.flatMap(keyword => countries.map(country => ({ keyword, country })));
  const status = { id: randomUUID(), countries, state: "running", total: pairs.length,
    processed: 0, checked: 0, failed: 0, error: null };
  const job = { appId: app.id, status };
  jobs.set(status.id, job);
  active.set(app.id, job);

  let next = 0, stopped = false;
  async function run() {
    try {
      while (!stopped && next < pairs.length) {
        const { keyword, country } = pairs[next++];
        if (await checkRankPair(app, keyword, country)) status.checked++;
        else status.failed++;
        status.processed++;
      }
    } catch {
      stopped = true;
    }
  }

  job.done = Promise.all([run(), run()]).then(() => {
    status.state = stopped ? "failed" : "completed";
    if (stopped) status.error = "RANK_SOURCE_FAILED";
    job.finishedAt = Date.now();
    active.delete(app.id);
    return status;
  });
  return job;
}

function get(app, id) {
  const job = jobs.get(id);
  if (!job || job.appId !== app.id || (job.finishedAt && Date.now() - job.finishedAt >= retentionMs))
    throw new Error("RANK_CHECK_NOT_FOUND");
  return job.status;
}

module.exports = { overview, start, get };
