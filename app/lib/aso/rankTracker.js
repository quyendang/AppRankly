const { db } = require("../db");
const { createLimiter } = require("../utils/concurrency");
const scraper = require("./scraper");
const { markets } = require("./markets");

const storeOf = (app) => (app.platform === "google" ? "play" : "apple");
const searchLimit = createLimiter(2);

function searchRank(app, keyword, country, partial) {
  return searchLimit(async () => {
    const language = markets[country];
    try {
      const hits = app.platform === "google"
        ? await scraper.getPlaySearch(keyword.term, 100, country, language, { strict: true })
        : await scraper.getAppleSearch(keyword.term, country, 100, { strict: true, paced: true });
      const index = hits.findIndex(hit => (hit.appId || hit.bundleId) === app.packageName ||
        (app.appId != null && String(hit.id) === String(app.appId)));
      return { keywordId: keyword.id, term: keyword.term, country, language,
        rank: index < 0 ? null : index + 1, topN: hits.length };
    } catch (error) {
      if (!partial || error.message !== "RANK_SOURCE_FAILED") throw error;
      return { keywordId: keyword.id, failed: true };
    }
  });
}

function saveChecks(app, country, checks) {
  const platform = storeOf(app), language = markets[country];
  const ranks = [], failed = [];
  db.exec("BEGIN");
  try {
    const exists = db.prepare("SELECT 1 FROM aso_keyword WHERE id=? AND package_name=? AND platform=? AND tracked=1");
    const insert = db.prepare(`INSERT INTO aso_rank_history(keyword_id,package_name,platform,store,country,rank,top_n,checked_at,language)
      VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(keyword_id,store,country,checked_at)
      DO UPDATE SET rank=excluded.rank,top_n=excluded.top_n,language=excluded.language`);
    const attempt = db.prepare(`INSERT INTO aso_rank_attempt(keyword_id,country,checked_at,failed) VALUES(?,?,?,?)
      ON CONFLICT(keyword_id,country) DO UPDATE SET checked_at=excluded.checked_at,failed=excluded.failed`);
    for (const result of checks) {
      if (!exists.get(result.keywordId, app.packageName, platform)) continue;
      attempt.run(result.keywordId, country, result.checkedAt, result.failed ? 1 : 0);
      if (result.failed) failed.push(result.keywordId);
      else {
        insert.run(result.keywordId, app.packageName, platform, platform, country, result.rank, result.topN, result.checkedAt, language);
        ranks.push(result);
      }
    }
    db.exec("COMMIT");
  } catch (error) {
    db.exec("ROLLBACK");
    throw error;
  }
  return { ranks, failed };
}

async function checkRankPair(app, keyword, country) {
  const result = await searchRank(app, keyword, country, true);
  saveChecks(app, country, [{ ...result, checkedAt: new Date().toISOString() }]);
  return !result.failed;
}

// Keep the single-market response and transaction semantics for existing clients.
async function checkRanks(app, country, { partial = false } = {}) {
  if (typeof country !== "string" || !Object.hasOwn(markets, country)) throw new Error("INVALID_MARKET");
  const platform = storeOf(app);
  const selected = db.prepare(partial
    ? `SELECT k.id,k.term FROM aso_keyword k LEFT JOIN aso_rank_attempt a
      ON a.keyword_id=k.id AND a.country=?
      WHERE k.package_name=? AND k.platform=? AND k.tracked=1
      ORDER BY COALESCE(a.checked_at,(SELECT MAX(h.checked_at) FROM aso_rank_history h
        WHERE h.keyword_id=k.id AND h.store=k.platform AND h.country=?),'') ASC,k.id ASC LIMIT 20`
    : "SELECT id,term FROM aso_keyword WHERE package_name=? AND platform=? AND tracked=1 LIMIT 20"
  ).all(...(partial ? [country, app.packageName, platform, country] : [app.packageName, platform]));

  const checks = [];
  if (partial) checks.push(...await Promise.all(selected.map(keyword => searchRank(app, keyword, country, true))));
  else for (const keyword of selected) checks.push(await searchRank(app, keyword, country, false));

  const checkedAt = new Date().toISOString();
  const { ranks, failed } = saveChecks(app, country, checks.map(result => ({ ...result, checkedAt })));
  return { ranks: ranks.map(({ checkedAt, ...result }) => result), country, language: markets[country],
    source: "public_store_search", ...(partial ? { failed } : {}) };
}
module.exports = { checkRankPair, checkRanks, markets, storeOf };
