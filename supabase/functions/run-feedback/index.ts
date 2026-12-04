import { buildRunContext } from "./run_context.ts";
import { createClient } from "@supabase/supabase-js";
import { GeminiFeedback } from "./gemini.ts";
import { feedbackHandler, type Gateway, type State } from "./handler.ts";
import {
  raceDistanceSuggestion,
  raceHistoryLimit,
  raceHistoryStart,
} from "./race_distance.ts";
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const key = Deno.env.get("GEMINI_API_KEY")?.trim();
Deno.serve(feedbackHandler(
  (authorization): Gateway => {
    const url = Deno.env.get("SUPABASE_URL")!;
    const client = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
      ...options,
      global: { headers: { Authorization: authorization } },
    });
    const admin = createClient(
      url,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      options,
    );
    return {
      async authenticate(token) {
        const { data, error } = await client.auth.getUser(token);
        return error ? null : data.user?.id ?? null;
      },
      async read(runId) {
        const { data, error } = await client.rpc("my_run_feedback", {
          requested_run_id: runId,
        });
        if (error) throw error;
        return data as State;
      },
      async reserve(ownerId, runId) {
        // 자료 조회와 숫자 요약에 실패하면 예산을 예약하지 않습니다.
        const contextResult = await client.rpc("my_run_analysis", {
          requested_run_id: runId,
        });
        if (contextResult.error) throw contextResult.error;
        const context = buildRunContext(contextResult.data);
        const { data, error } = await admin.rpc("reserve_run_feedback", {
          owner_id: ownerId,
          target_run: runId,
        });
        if (error) throw error;
        const state = data as State;
        return state.summary
          ? { ...state, summary: { ...state.summary, context } }
          : state;
      },
      async suggestRaceDistance(ownerId) {
        const now = new Date();
        const { data, error } = await client.from("runs")
          .select("ended_at,distance_m")
          .eq("user_id", ownerId)
          .eq("review_pending", false)
          .neq("integrity_status", "rejected")
          .gte("distance_m", 1000)
          .gte("duration_sec", 60)
          .gt("ended_at", raceHistoryStart(now))
          .lte("ended_at", now.toISOString())
          .limit(raceHistoryLimit);
        if (error) return;
        return raceDistanceSuggestion(data, now);
      },
      async finish(requestId, result) {
        const { error } = await admin.rpc("finish_run_feedback", {
          request_id: requestId,
          feedback_message: result?.message ?? null,
          input_count: result?.inputTokens ?? 0,
          output_count: result?.outputTokens ?? 0,
        });
        if (error) throw error;
      },
    };
  },
  key
    // 모델 이름은 서버 비밀값 GEMINI_MODEL로 바꿀 수 있습니다(없으면 기본 모델).
    ? new GeminiFeedback(
      key,
      fetch,
      Deno.env.get("GEMINI_MODEL")?.trim() || undefined,
    )
    : null,
  Deno.env.get("RUN_FEEDBACK_HEART_SHARING") === "true",
));
