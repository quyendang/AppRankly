// App Store territories and Google Play free-app distribution, including grouped locations.
// Apple: https://developer.apple.com/help/app-store-connect/reference/pricing-and-availability/app-store-pricing-and-availability-start-times-by-country-or-region/
// https://support.apple.com/en-us/118205 confirms both Niger and Nigeria.
// Google: https://play.google.com/supported-locations (Palau is grouped with the US)
const byLanguage = {
  en: `ag ai au bb bm bs bt bw bz ca dm fj fm gb gd gh gm gy ie jm ke kn ky lc lr
       ms mt mu mv mw na ng nr nz pg ph pw sb sc sg sl sz tc to tt ug us vc vg vu za zm zw`,
  ar: "ae bh dz eg iq jo kw lb ly ma mr om qa sa tn ye",
  az: "az",
  bg: "bg",
  bs: "ba",
  cs: "cz",
  da: "dk",
  de: "at ch de",
  el: "cy gr",
  es: "ar bo cl co cr do ec es gt hn mx ni pa pe py sv uy ve",
  et: "ee",
  fa: "af",
  fi: "fi",
  fr: "be bf bj cd cg ci cm fr ga lu mg ml ne sn td",
  he: "il",
  hi: "in",
  hr: "hr",
  hu: "hu",
  hy: "am",
  id: "id",
  is: "is",
  it: "it",
  ja: "jp",
  ka: "ge",
  kk: "kz",
  km: "kh",
  ko: "kr",
  ky: "kg",
  lo: "la",
  lt: "lt",
  lv: "lv",
  mk: "mk",
  ms: "bn my",
  mn: "mn",
  my: "mm",
  ne: "np",
  nl: "nl sr",
  no: "no",
  pl: "pl",
  pt: "ao br cv gw mz pt st",
  ro: "md ro",
  ru: "by ru",
  si: "lk",
  sk: "sk",
  sl: "si",
  sq: "al xk",
  sr: "me rs",
  sv: "se",
  sw: "tz",
  th: "th",
  tg: "tj",
  tk: "tm",
  tr: "tr",
  uk: "ua",
  ur: "pk",
  uz: "uz",
  vi: "vn",
  rw: "rw",
  "zh-CN": "cn",
  "zh-TW": "hk mo tw",
};
const markets = Object.freeze(Object.fromEntries(Object.entries(byLanguage).flatMap(
  ([language, countries]) => countries.split(/\s+/).map(country => [country, language]),
)));
const rankMarkets = Object.entries(markets).map(([country, language]) => ({ country, language }));
const MAX_RANK_COUNTRIES = 20;

function validRankCountries(countries) {
  return Array.isArray(countries) && countries.length >= 1 && countries.length <= MAX_RANK_COUNTRIES &&
    new Set(countries).size === countries.length &&
    countries.every(code => typeof code === "string" && Object.hasOwn(markets, code));
}

module.exports = { markets, rankMarkets, validRankCountries };
