import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.8";

const NO_STORE_HEADERS = {
  "Cache-Control": "no-store, private, max-age=0",
  "CDN-Cache-Control": "no-store",
  "Cloudflare-CDN-Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Content-Type": "application/json",
};

const DEFAULT_FROM_EMAIL = "NECXA <hello@necxa.uk>";
const APP_WEB_URL = Deno.env.get("NECXA_PUBLIC_APP_URL")?.trim() || "https://necxa.uk";

interface LocalizedCampaignCopy {
  title: string;
  in_app_body: string;
  email_subject: string;
  email_preheader: string;
  email_headline: string;
  email_body_html: string;
  cta_label: string;
}

interface CampaignTemplate extends LocalizedCampaignCopy {
  id: string;
  week_order: number;
  slug: string;
  banner_url: string;
  deep_link: string;
  translations?: Record<string, Partial<LocalizedCampaignCopy>>;
}

interface EligibleUser {
  user_id: string;
  email: string | null;
  full_name: string;
  preferred_language?: string | null;
  device_region?: string | null;
  last_week_order: number;
  next_week_order: number;
  email_opt_in: boolean;
  inapp_opt_in: boolean;
  total_sent: number;
  unsubscribe_token: string | null;
}

function resolveCampaignCopy(
  campaign: CampaignTemplate,
  rawLang?: string | null,
): { lang: "en" | "sw"; copy: LocalizedCampaignCopy } {
  const normalized = (rawLang ?? "en").toLowerCase().trim();
  const lang: "en" | "sw" = normalized.startsWith("sw") ? "sw" : "en";
  const tr = lang !== "en" ? campaign.translations?.[lang] : undefined;
  return {
    lang,
    copy: {
      title: tr?.title || campaign.title,
      in_app_body: tr?.in_app_body || campaign.in_app_body,
      email_subject: tr?.email_subject || campaign.email_subject,
      email_preheader: tr?.email_preheader || campaign.email_preheader,
      email_headline: tr?.email_headline || campaign.email_headline,
      email_body_html: tr?.email_body_html || campaign.email_body_html,
      cta_label: tr?.cta_label || campaign.cta_label,
    },
  };
}

function timingSafeEquals(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function escapeHtml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function buildEmailHtml(params: {
  recipientName: string;
  campaign: CampaignTemplate;
  copy: LocalizedCampaignCopy;
  lang: "en" | "sw";
  unsubscribeUrl: string;
}): string {
  const { recipientName, campaign, copy, lang, unsubscribeUrl } = params;
  const safeName = escapeHtml(recipientName);
  const safeHeadline = escapeHtml(copy.email_headline);
  const safePreheader = escapeHtml(copy.email_preheader);
  const safeCta = escapeHtml(copy.cta_label);
  const safeBanner = escapeHtml(campaign.banner_url);
  const safeUnsub = escapeHtml(unsubscribeUrl);
  const safeCtaUrl = escapeHtml(APP_WEB_URL);
  const isSw = lang === "sw";
  const kicker = isSw ? "Taarifa ya Wiki ya NECXA" : "NECXA Weekly Update";
  const greeting = isSw ? `Habari ${safeName},` : `Hi ${safeName},`;
  const sentBy = isSw
    ? `Imetumwa na <strong>NECXA</strong> (<a href="mailto:hello@necxa.uk" style="color:#38bdf8;text-decoration:none;">hello@necxa.uk</a>). Unapokea taarifa moja pekee ya wiki kila baada ya siku 7.`
    : `Sent by <strong>NECXA</strong> (<a href="mailto:hello@necxa.uk" style="color:#38bdf8;text-decoration:none;">hello@necxa.uk</a>). You receive at most one weekly highlight every 7 days.`;
  const unsubPrompt = isSw
    ? `Hutaki barua pepe hizi? <a href="${safeUnsub}" style="color:#a78bfa;text-decoration:underline;">Jiondoe kwa kubofya mara moja</a>.`
    : `Don&apos;t want these emails? <a href="${safeUnsub}" style="color:#a78bfa;text-decoration:underline;">Unsubscribe with one click</a>.`;

  return `<!DOCTYPE html>
<html lang="${lang}">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${safeHeadline}</title>
</head>
<body style="margin:0;padding:0;background-color:#070816;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#e8ecff;">
  <span style="display:none;max-height:0;overflow:hidden;opacity:0;">${safePreheader}</span>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background-color:#070816;padding:24px 12px;">
    <tr>
      <td align="center">
        <table role="presentation" width="600" cellspacing="0" cellpadding="0" style="max-width:600px;width:100%;background-color:#0e122b;border:1px solid #202854;border-radius:16px;overflow:hidden;">
          <tr>
            <td style="padding:0;background-color:#090c1f;">
              <img src="${safeBanner}" alt="${safeHeadline}" width="600" style="display:block;width:100%;max-width:600px;height:auto;border:0;" />
            </td>
          </tr>
          <tr>
            <td style="padding:28px 28px 12px 28px;">
              <p style="margin:0 0 8px 0;font-size:12px;letter-spacing:1.2px;text-transform:uppercase;color:#38bdf8;font-weight:700;">
                ${kicker}
              </p>
              <h1 style="margin:0 0 14px 0;font-size:24px;line-height:1.25;color:#ffffff;font-weight:800;">
                ${safeHeadline}
              </h1>
              <p style="margin:0 0 14px 0;font-size:15px;line-height:1.6;color:#cbd5f5;">
                ${greeting}
              </p>
              <div style="font-size:15px;line-height:1.65;color:#cbd5f5;">
                ${copy.email_body_html}
              </div>
            </td>
          </tr>
          <tr>
            <td style="padding:12px 28px 32px 28px;">
              <a href="${safeCtaUrl}" style="display:inline-block;padding:13px 26px;border-radius:999px;background:linear-gradient(90deg,#7c3aed,#06b6d4);color:#ffffff;text-decoration:none;font-weight:700;font-size:14px;">
                ${safeCta}
              </a>
            </td>
          </tr>
          <tr>
            <td style="padding:18px 28px;border-top:1px solid #1d2448;background-color:#0a0d20;font-size:12px;line-height:1.5;color:#8c96c7;">
              <p style="margin:0 0 6px 0;">
                ${sentBy}
              </p>
              <p style="margin:0;">
                ${unsubPrompt}
              </p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

async function sendResendEmail(params: {
  resendApiKey: string;
  fromEmail: string;
  toEmail: string;
  subject: string;
  html: string;
  unsubscribeUrl: string;
}): Promise<{ id?: string; error?: string }> {
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${params.resendApiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: params.fromEmail,
      to: [params.toEmail],
      subject: params.subject,
      html: params.html,
      headers: {
        "List-Unsubscribe": `<${params.unsubscribeUrl}>`,
        "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
      },
    }),
  });

  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    return {
      error: payload?.message || `Resend HTTP ${response.status}`,
    };
  }
  return { id: payload?.id };
}

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL")?.trim() ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim() ?? "";
  const resendApiKey = Deno.env.get("RESEND_API_KEY")?.trim() ?? "";
  const fromEmail = Deno.env.get("CAMPAIGN_FROM_EMAIL")?.trim() || DEFAULT_FROM_EMAIL;
  const cronSecret = Deno.env.get("CAMPAIGN_CRON_SECRET")?.trim() ?? "";
  const functionBaseUrl = `${supabaseUrl}/functions/v1/weekly-relations-digest`;

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY" }),
      { status: 500, headers: NO_STORE_HEADERS },
    );
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // ── One-click Unsubscribe (GET or RFC 8058 POST with ?unsubscribe=<token>) ──
  const url = new URL(req.url);
  const unsubscribeToken = url.searchParams.get("unsubscribe")?.trim();
  if (unsubscribeToken) {
    const { data: stateRow, error } = await supabase
      .from("user_campaign_state")
      .update({
        email_opt_in: false,
        unsubscribed_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      })
      .eq("unsubscribe_token", unsubscribeToken)
      .select("user_id")
      .maybeSingle();

    if (error || !stateRow) {
      return new Response(
        `<!DOCTYPE html><html><body style="font-family:sans-serif;background:#070816;color:#fff;padding:40px;text-align:center;">
          <h2>Unsubscribe link not found</h2>
          <p>This link may already have expired or is invalid.</p>
        </body></html>`,
        {
          status: 404,
          headers: { ...NO_STORE_HEADERS, "Content-Type": "text/html; charset=utf-8" },
        },
      );
    }

    return new Response(
      `<!DOCTYPE html><html><body style="font-family:sans-serif;background:#070816;color:#fff;padding:40px;text-align:center;">
        <h2 style="color:#38bdf8;">You're unsubscribed from NECXA weekly emails</h2>
        <p style="color:#cbd5f5;">You won't receive any more weekly highlight emails from hello@necxa.uk. You can still manage in-app notifications anytime inside NECXA.</p>
      </body></html>`,
      {
        status: 200,
        headers: { ...NO_STORE_HEADERS, "Content-Type": "text/html; charset=utf-8" },
      },
    );
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: NO_STORE_HEADERS,
    });
  }

  // ── Auth check: x-cron-secret OR service_role Bearer token ──
  const providedSecret = req.headers.get("x-cron-secret")?.trim() ?? "";
  const authHeader = req.headers.get("authorization")?.trim() ?? "";
  const providedBearer = authHeader.toLowerCase().startsWith("bearer ")
    ? authHeader.slice(7).trim()
    : "";

  const secretOk = cronSecret.length > 0 && providedSecret.length > 0 &&
    timingSafeEquals(providedSecret, cronSecret);
  const serviceRoleOk = providedBearer.length > 0 &&
    timingSafeEquals(providedBearer, serviceRoleKey);

  if (!secretOk && !serviceRoleOk) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), {
      status: 401,
      headers: NO_STORE_HEADERS,
    });
  }

  const body = await req.json().catch(() => ({}));
  const dryRun = Boolean(body?.dryRun);
  const testUserId = typeof body?.testUserId === "string" ? body.testUserId.trim() : "";
  const requestedWeekOrder = Number.isFinite(Number(body?.weekOrder))
    ? Number(body.weekOrder)
    : null;
  const limit = Math.max(1, Math.min(Number(body?.limit) || 100, 500));

  // Load active templates indexed by week_order
  const { data: templates, error: templatesErr } = await supabase
    .from("campaign_templates")
    .select("*")
    .eq("is_active", true)
    .order("week_order", { ascending: true });

  if (templatesErr || !templates || templates.length === 0) {
    return new Response(
      JSON.stringify({ error: "No active campaign_templates found", details: templatesErr?.message }),
      { status: 500, headers: NO_STORE_HEADERS },
    );
  }

  const templateByWeek = new Map<number, CampaignTemplate>();
  for (const t of templates as CampaignTemplate[]) {
    templateByWeek.set(t.week_order, t);
  }

  // Fetch either single test user OR batch of strictly eligible users
  let users: EligibleUser[] = [];
  if (testUserId) {
    const { data: profile } = await supabase
      .from("profiles")
      .select("id, email, full_name, preferred_language, device_region")
      .eq("id", testUserId)
      .maybeSingle();

    if (!profile) {
      return new Response(JSON.stringify({ error: "testUserId not found in profiles" }), {
        status: 404,
        headers: NO_STORE_HEADERS,
      });
    }

    const { data: state } = await supabase
      .from("user_campaign_state")
      .select("last_week_order, email_opt_in, inapp_opt_in, total_sent, unsubscribe_token")
      .eq("user_id", testUserId)
      .maybeSingle();

    const nextWeek = requestedWeekOrder && templateByWeek.has(requestedWeekOrder)
      ? requestedWeekOrder
      : (((state?.last_week_order ?? 0) % templates.length) + 1);

    users = [{
      user_id: profile.id,
      email: profile.email,
      full_name: profile.full_name || "NECXA Member",
      preferred_language: profile.preferred_language ?? "en",
      device_region: profile.device_region ?? null,
      last_week_order: state?.last_week_order ?? 0,
      next_week_order: nextWeek,
      email_opt_in: state?.email_opt_in ?? true,
      inapp_opt_in: state?.inapp_opt_in ?? true,
      total_sent: state?.total_sent ?? 0,
      unsubscribe_token: state?.unsubscribe_token ?? null,
    }];
  } else {
    const { data: eligible, error: eligibleErr } = await supabase.rpc(
      "get_eligible_weekly_campaign_users",
      { p_limit: limit },
    );
    if (eligibleErr) {
      return new Response(
        JSON.stringify({ error: "Failed to fetch eligible users", details: eligibleErr.message }),
        { status: 500, headers: NO_STORE_HEADERS },
      );
    }
    users = (eligible ?? []) as EligibleUser[];
  }

  if (dryRun) {
    return new Response(
      JSON.stringify({
        ok: true,
        dryRun: true,
        fromEmail,
        eligibleCount: users.length,
        preview: users.slice(0, 25).map((u) => ({
          user_id: u.user_id,
          email: u.email,
          next_week_order: u.next_week_order,
          campaign_slug: templateByWeek.get(u.next_week_order)?.slug ?? null,
          email_opt_in: u.email_opt_in,
          inapp_opt_in: u.inapp_opt_in,
        })),
      }),
      { status: 200, headers: NO_STORE_HEADERS },
    );
  }

  if (!resendApiKey) {
    return new Response(
      JSON.stringify({ error: "Missing RESEND_API_KEY secret for email delivery" }),
      { status: 500, headers: NO_STORE_HEADERS },
    );
  }

  let emailsSent = 0;
  let inAppSent = 0;
  let failures = 0;
  const nowIso = new Date().toISOString();

  for (const user of users) {
    const campaign = templateByWeek.get(user.next_week_order);
    if (!campaign) continue;

    // Ensure user_campaign_state row exists so unsubscribe_token is always valid
    const unsubToken = user.unsubscribe_token || crypto.randomUUID();
    const { error: stateInitErr } = await supabase
      .from("user_campaign_state")
      .upsert(
        {
          user_id: user.user_id,
          unsubscribe_token: unsubToken,
          updated_at: nowIso,
        },
        { onConflict: "user_id", ignoreDuplicates: false },
      );

    if (stateInitErr) {
      failures++;
      continue;
    }

    const unsubscribeUrl = `${functionBaseUrl}?unsubscribe=${encodeURIComponent(unsubToken)}`;
    const { lang, copy } = resolveCampaignCopy(campaign, user.preferred_language);
    let anyChannelDelivered = false;

    // 1. In-app notification
    if (user.inapp_opt_in) {
      const { error: notifErr } = await supabase.from("notifications").insert({
        user_id: user.user_id,
        notification_type: "campaign_weekly",
        title: copy.title,
        body: copy.in_app_body,
        metadata: {
          campaign_id: campaign.id,
          slug: campaign.slug,
          week_order: campaign.week_order,
          language: lang,
          region: user.device_region ?? null,
          banner_url: campaign.banner_url,
          deep_link: campaign.deep_link,
          cta_label: copy.cta_label,
        },
        is_read: false,
        is_sent: true,
        sent_at: nowIso,
      });

      await supabase.from("user_campaign_log").insert({
        user_id: user.user_id,
        campaign_id: campaign.id,
        week_order: campaign.week_order,
        channel: "in_app",
        status: notifErr ? "failed" : "sent",
        error_message: notifErr?.message ?? null,
        sent_at: nowIso,
      });

      if (notifErr) {
        failures++;
      } else {
        inAppSent++;
        anyChannelDelivered = true;
      }
    }

    // 2. Email via Resend (from hello@necxa.uk)
    if (user.email_opt_in && user.email) {
      const html = buildEmailHtml({
        recipientName: user.full_name,
        campaign,
        copy,
        lang,
        unsubscribeUrl,
      });

      const resendRes = await sendResendEmail({
        resendApiKey,
        fromEmail,
        toEmail: user.email,
        subject: copy.email_subject,
        html,
        unsubscribeUrl,
      });

      await supabase.from("user_campaign_log").insert({
        user_id: user.user_id,
        campaign_id: campaign.id,
        week_order: campaign.week_order,
        channel: "email",
        status: resendRes.error ? "failed" : "sent",
        provider_message_id: resendRes.id ?? null,
        error_message: resendRes.error ?? null,
        sent_at: nowIso,
      });

      if (resendRes.error) {
        failures++;
      } else {
        emailsSent++;
        anyChannelDelivered = true;
      }
    }

    // Advance rotation state ONLY if not a dryRun and at least one channel succeeded
    // (For testUserId sends, keep state untouched so normal weekly rotation stays accurate.)
    if (anyChannelDelivered && !testUserId) {
      await supabase
        .from("user_campaign_state")
        .update({
          last_week_order: campaign.week_order,
          last_campaign_id: campaign.id,
          last_sent_at: nowIso,
          total_sent: (user.total_sent ?? 0) + 1,
          updated_at: nowIso,
        })
        .eq("user_id", user.user_id);
    }
  }

  return new Response(
    JSON.stringify({
      ok: true,
      fromEmail,
      processed: users.length,
      emailsSent,
      inAppSent,
      failures,
      testMode: Boolean(testUserId),
    }),
    { status: 200, headers: NO_STORE_HEADERS },
  );
});
