// Minimal AWS client for Secrets Manager GetSecretValue - no SDK dependency.
// Credentials: environment variables first, otherwise the EC2 instance role via IMDSv2.
// Requests are signed with Signature Version 4.

"use strict";

const crypto = require("crypto");

const IMDS = "http://169.254.169.254";

const sha256 = (data) => crypto.createHash("sha256").update(data, "utf8").digest("hex");
const hmac = (key, data) => crypto.createHmac("sha256", key).update(data, "utf8").digest();

// ---------- credentials ----------

let cached = null;

async function imdsCredentials() {
  const tokenRes = await fetch(IMDS + "/latest/api/token", {
    method: "PUT",
    headers: { "X-aws-ec2-metadata-token-ttl-seconds": "21600" },
    signal: AbortSignal.timeout(2000),
  });
  if (!tokenRes.ok) throw new Error("IMDSv2 token request failed: " + tokenRes.status);
  const token = await tokenRes.text();
  const h = { "X-aws-ec2-metadata-token": token };

  const roleRes = await fetch(IMDS + "/latest/meta-data/iam/security-credentials/", { headers: h, signal: AbortSignal.timeout(2000) });
  if (!roleRes.ok) throw new Error("no instance role attached");
  const role = (await roleRes.text()).split("\n")[0].trim();

  const credRes = await fetch(IMDS + "/latest/meta-data/iam/security-credentials/" + encodeURIComponent(role), { headers: h, signal: AbortSignal.timeout(2000) });
  if (!credRes.ok) throw new Error("instance role credentials request failed: " + credRes.status);
  const c = await credRes.json();
  return {
    accessKeyId: c.AccessKeyId,
    secretAccessKey: c.SecretAccessKey,
    sessionToken: c.Token,
    expires: Date.parse(c.Expiration),
  };
}

async function getCredentials() {
  if (process.env.AWS_ACCESS_KEY_ID && process.env.AWS_SECRET_ACCESS_KEY) {
    return {
      accessKeyId: process.env.AWS_ACCESS_KEY_ID,
      secretAccessKey: process.env.AWS_SECRET_ACCESS_KEY,
      sessionToken: process.env.AWS_SESSION_TOKEN,
    };
  }
  // refresh 5 minutes before the instance-role credentials expire
  if (!cached || Date.now() > cached.expires - 5 * 60 * 1000) cached = await imdsCredentials();
  return cached;
}

// ---------- Signature Version 4 ----------

function sign({ method, url, headers, body, region, service, creds, now }) {
  const u = new URL(url);
  const amzDate = (now || new Date()).toISOString().replace(/[:-]|\.\d{3}/g, "");
  const dateStamp = amzDate.slice(0, 8);

  const all = { ...headers, host: u.host, "x-amz-date": amzDate };
  if (creds.sessionToken) all["x-amz-security-token"] = creds.sessionToken;

  const names = Object.keys(all).map((k) => k.toLowerCase()).sort();
  const lower = {};
  for (const [k, v] of Object.entries(all)) lower[k.toLowerCase()] = String(v).trim().replace(/\s+/g, " ");
  const canonicalHeaders = names.map((n) => n + ":" + lower[n] + "\n").join("");
  const signedHeaders = names.join(";");

  const canonicalQuery = [...u.searchParams.entries()]
    .map(([k, v]) => [encodeURIComponent(k), encodeURIComponent(v)])
    .sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] < b[1] ? -1 : 1))
    .map(([k, v]) => k + "=" + v)
    .join("&");

  const canonicalRequest = [
    method, u.pathname || "/", canonicalQuery, canonicalHeaders, signedHeaders, sha256(body || ""),
  ].join("\n");

  const scope = `${dateStamp}/${region}/${service}/aws4_request`;
  const stringToSign = ["AWS4-HMAC-SHA256", amzDate, scope, sha256(canonicalRequest)].join("\n");

  const kDate = hmac("AWS4" + creds.secretAccessKey, dateStamp);
  const kRegion = hmac(kDate, region);
  const kService = hmac(kRegion, service);
  const kSigning = hmac(kService, "aws4_request");
  const signature = crypto.createHmac("sha256", kSigning).update(stringToSign, "utf8").digest("hex");

  const out = { ...headers, "x-amz-date": amzDate };
  if (creds.sessionToken) out["x-amz-security-token"] = creds.sessionToken;
  out.authorization =
    `AWS4-HMAC-SHA256 Credential=${creds.accessKeyId}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`;
  return out;
}

// ---------- Secrets Manager ----------

async function getSecretValue(secretId, { region, endpoint } = {}) {
  region = region || process.env.AWS_REGION || "us-east-1";
  // In AWS this resolves to the Secrets Manager VPC interface endpoint (private DNS)
  const url = endpoint || `https://secretsmanager.${region}.amazonaws.com/`;
  const body = JSON.stringify({ SecretId: secretId });
  const creds = await getCredentials();
  const headers = sign({
    method: "POST",
    url,
    region,
    service: "secretsmanager",
    creds,
    body,
    headers: {
      "content-type": "application/x-amz-json-1.1",
      "x-amz-target": "secretsmanager.GetSecretValue",
    },
  });

  const res = await fetch(url, { method: "POST", headers, body, signal: AbortSignal.timeout(5000) });
  const text = await res.text();
  if (!res.ok) {
    let type = "SecretsManagerError";
    try { type = JSON.parse(text).__type || type; } catch (e) { /* not json */ }
    throw new Error(`GetSecretValue failed: ${res.status} ${type}`);
  }
  return JSON.parse(text);
}

module.exports = { getSecretValue, sign };
