import React, { useCallback, useEffect, useState } from "react";
import { useTranslation } from "react-i18next";
import { Sparkles, Trash2 } from "lucide-react";
import { api, Button, FormField, Panel } from "./components.jsx";
import { RankHistory } from "./insights.jsx";
import { toast } from "./motion.jsx";

const path = "/api/aso/keyword-rankings";
const limit = 20;

function regionNames(language) {
  const names = new Intl.DisplayNames([language], { type: "region" });
  return country => names.of(country.toUpperCase());
}

function folded(value) {
  return value.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replaceAll("đ", "d");
}

export function RankMarketSettings({ settings, onSaved, onError }) {
  const { t, i18n } = useTranslation();
  const [countries, setCountries] = useState(null);
  const [query, setQuery] = useState("");
  const [busy, setBusy] = useState(false);
  const saved = settings.rankCountries;
  const selected = countries || saved;
  const name = regionNames(i18n.language);
  const sorted = [...settings.rankMarkets].sort((a, b) => name(a.country).localeCompare(name(b.country), i18n.language));
  const search = folded(query.trim());
  const matches = sorted.filter(({ country }) => folded(name(country)).includes(search) || country.includes(search));

  async function save(event) {
    event.preventDefault();
    setBusy(true);
    try {
      onSaved(await api("/api/settings", { method: "PUT", body: { rankCountries: selected } }));
      setCountries(null);
    } catch (error) {
      onError(error);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="rank-market-settings" onSubmit={save}>
      <h3>{t("rankingMarkets")}</h3>
      <p className="fine-print">{t("rankingMarketsHelp", { count: selected.length, limit })}</p>
      <p>{selected.map(name).join(", ")}</p>
      <FormField label={t("searchRankMarkets")}>
        <input value={query} onChange={event => setQuery(event.target.value)} />
      </FormField>
      <fieldset className="rank-market-options" disabled={busy}>
        <legend className="sr-only">{t("rankingMarkets")}</legend>
        {matches.map(({ country }) => {
          const checked = selected.includes(country);
          return <label key={country}>
            <input type="checkbox" checked={checked} disabled={checked ? selected.length === 1 : selected.length >= limit}
              onChange={() => setCountries(checked ? selected.filter(code => code !== country) : [...selected, country])} />
            {name(country)} · {country.toUpperCase()}
          </label>;
        })}
        {!matches.length && <p className="fine-print">{t("noRankMarkets")}</p>}
      </fieldset>
      <Button type="submit" primary disabled={busy || !countries || selected.join() === saved.join()}>
        {t(busy ? "saving" : "save")}
      </Button>
    </form>
  );
}

function position(cell, t) {
  switch (cell.status) {
    case "ranked": return `#${cell.rank}`;
    case "outside": return t("rankNotFound", { count: cell.topN });
    case "no_results": return t("rankNoResults");
    case "source_failed": return t("rankSourceFailed");
    default: return t("rankUnchecked");
  }
}

function RankCell({ cell, formatDate, t }) {
  const date = cell.checkedAt && formatDate(cell.checkedAt);
  const previous = cell.rank != null ? `#${cell.rank}` : cell.topN
    ? t("rankNotFound", { count: cell.topN }) : t("rankNoResults");
  return <td className="rank-cell">
    <span>{position(cell, t)}</span>
    {date && <small>{cell.status === "source_failed" ? `${previous} · ${date}` : date}</small>}
  </td>;
}

export function KeywordRankings({ appId, revision, events, theme, formatDate, onSuggest, onError }) {
  const { t, i18n } = useTranslation();
  const [data, setData] = useState(null);
  const [history, setHistory] = useState([]);
  const [job, setJob] = useState(null);
  const [busy, setBusy] = useState(false);
  const [retry, setRetry] = useState(0);
  const [error, setError] = useState("");
  const query = "?appId=" + encodeURIComponent(appId);
  const name = regionNames(i18n.language);

  const load = useCallback(async signal => {
    const next = await api(path + query, { signal });
    if (signal?.aborted) return;
    setData(next);
    if (next.activeJob) setJob(current => current?.id === next.activeJob.id ? current : next.activeJob);
    setHistory((await api("/api/aso/ranks/history" + query, { signal })).history);
  }, [query]);

  const failed = useCallback(error => {
    if (error.name === "AbortError") return;
    if (error.message === "AUTH_REQUIRED") onError(error);
    setError(error.message);
  }, [onError]);

  useEffect(() => {
    const abort = new AbortController();
    setError("");
    load(abort.signal).catch(failed);
    return () => abort.abort();
  }, [load, failed, revision, retry]);

  const jobId = job?.state === "running" ? job.id : null;
  useEffect(() => {
    if (!jobId) return;
    const abort = new AbortController();
    let timer;
    async function poll() {
      try {
        const next = await api(path + "/checks/" + jobId + query, { signal: abort.signal });
        if (abort.signal.aborted) return;
        setError("");
        if (next.state === "running") {
          setJob(next);
          timer = setTimeout(poll, 3000);
        } else {
          setJob(next);
          setRetry(value => value + 1);
        }
      } catch (error) {
        if (abort.signal.aborted) return;
        if (error.message === "RANK_CHECK_NOT_FOUND") {
          setJob(null);
          setRetry(value => value + 1);
        } else {
          failed(error);
          timer = setTimeout(poll, 6000);
        }
      }
    }
    timer = setTimeout(poll, 3000);
    return () => { clearTimeout(timer); abort.abort(); };
  }, [jobId, query, failed]);

  async function mutate(operation) {
    setBusy(true);
    setError("");
    try { await operation(); }
    catch (error) { failed(error); }
    finally { setBusy(false); }
  }

  const markets = data?.markets || [];
  const rows = data?.keywords || [];
  const selected = new Set(markets.map(({ country }) => country));
  return <>
    <Panel title={t("keywords")} action={<div className="panel-actions">
      <Button icon={Sparkles} disabled={!data || busy} onClick={() => onSuggest(markets[0]?.country, rows.length)}>{t("suggestKeywords")}</Button>
      <Button disabled={busy || !!jobId || !rows.length} onClick={() => mutate(async () => {
        setJob(await api(path + "/checks", { method: "POST", body: { appId } }));
      })}>{t("checkRanks")}</Button>
    </div>}>
      <p className="fine-print">{t("rankBatchHelp")}</p>
      {job && <div role="status" className="rank-progress">
        {jobId && <progress value={job.processed} max={job.total || 1} aria-label={t("rankCheckProgress", job)} />}
        <span>{t(jobId ? "rankCheckProgress" : job.state === "failed" ? "rankCheckFailed" : "rankCheckDone", job)}</span>
      </div>}
      <form className="inline-form" onSubmit={event => {
        event.preventDefault();
        const form = event.currentTarget;
        const term = new FormData(form).get("term");
        mutate(async () => {
          await api("/api/aso/keywords", { method: "POST", body: { appId, term } });
          form.reset();
          await load();
          toast(t("keywordCreated"));
        });
      }}>
        <input name="term" required maxLength={80} aria-label={t("keyword")} placeholder={t("keywordPlaceholder")} />
        <Button type="submit" primary disabled={busy}>{t("addKeyword")}</Button>
      </form>
      {error && <div role="alert">
        <p className="content-message">{t(error, { defaultValue: t("OPERATION_FAILED") })}</p>
        <Button onClick={() => setRetry(value => value + 1)}>{t("retry")}</Button>
      </div>}
      {!data && !error && <p role="status">{t("loading")}</p>}
      {!!rows.length && <div className="table-scroll rank-table-scroll" tabIndex={0} role="region" aria-label={t("keywords")}>
        <table className="rank-table">
          <thead><tr>
            <th scope="col">{t("keyword")}</th>
            {markets.map(({ country }) => <th scope="col" key={country}>{name(country)}</th>)}
            <th scope="col">{t("date")}</th>
          </tr></thead>
          <tbody>{rows.map(row => <tr key={row.id}>
            <th scope="row"><div className="rank-keyword">
              <span>{row.term}</span>
              <button type="button" className="icon-button" aria-label={t("delete") + " " + row.term} disabled={busy}
                onClick={() => mutate(async () => {
                  await api("/api/aso/keywords/" + row.id, { method: "DELETE" });
                  await load();
                })}><Trash2 className="icon" /></button>
            </div></th>
            {markets.map(({ country }) => <RankCell key={country} cell={row.ranks[country]} formatDate={formatDate} t={t} />)}
            <td className="rank-cell">{formatDate(row.checkedAt)}</td>
          </tr>)}</tbody>
        </table>
      </div>}
      {data && !rows.length && <p className="content-message">{t("noKeywords")}</p>}
    </Panel>
    <RankHistory history={history.filter(row => selected.has(row.country))} events={events} theme={theme} />
  </>;
}
