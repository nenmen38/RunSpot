import { feedbackComparison } from "./comparison.ts";
import { GeminiFeedback, safeSummary, type Summary } from "./gemini.ts";
import { describeFailure } from "./handler.ts";
import { feedbackHandler, type Gateway, type State } from "./handler.ts";
import { raceDistanceSuggestion } from "./race_distance.ts";
function assert(ok: boolean, message = "검증 실패") {
  if (!ok) throw new Error(message);
}
const summary: Summary = {
  current: { distance_m: 3000, duration_sec: 1200, pace_seconds_per_km: 400 },
  previous: {
    count: 0,
    total_distance_m: 0,
    total_duration_sec: 0,
    average_distance_m: null,
    pace_seconds_per_km: null,
  },
};
const runId = "10000000-0000-0000-0000-000000000081";
const next = "2026-10-16T00:00:00Z";
function request(body: unknown = { run_id: runId }, token = "test") {
  return new Request("https://example.com", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
    body: JSON.stringify(body),
  });
}
function fixture(status = "available") {
  let state: State = { status };
  let calls = 0, reservations = 0, finishes = 0;
  const gateway: Gateway = {
    async authenticate(token) {
      return token === "test" ? "owner" : null;
    },
    async read() {
      return state;
    },
    async reserve(owner, id) {
      assert(owner === "owner" && id === runId);
      if (state.status !== "available") return state;
      reservations++;
      state = { status: "processing", next_available_at: next };
      return {
        status: "reserved",
        request_id: "reservation",
        summary,
        next_available_at: next,
      };
    },
    async finish(_, result) {
      finishes++;
      state = result
        ? {
          status: "ready",
          message: result.message,
          created_at: "2026-10-13T00:00:00Z",
        }
        : { status: "cooldown", next_available_at: next };
    },
    suggestRaceDistance() {
      return Promise.resolve(undefined);
    },
  };
  const generator = {
    async generate() {
      calls++;
      return {
        message: "러닝 기록을 남기셨습니다.",
        inputTokens: 200,
        outputTokens: 100,
      };
    },
  };
  return {
    gateway,
    generator,
    counts: () => ({ calls, reservations, finishes }),
  };
}
Deno.test("인증·입력·타인 접근 실패는 AI를 호출하지 않습니다", async () => {
  const f = fixture();
  const handler = feedbackHandler(() => f.gateway, f.generator);
  assert((await handler(request(undefined, "bad"))).status === 401);
  assert(
    (await handler(request({ run_id: runId, email: "private" }))).status ===
      400,
  );
  f.gateway.read = async () => {
    throw new Error("denied");
  };
  assert((await handler(request())).status === 403);
  assert(f.counts().calls === 0);
});
Deno.test("키 미설정과 기존 결과·한도는 예약과 AI 호출이 없습니다", async () => {
  for (
    const status of [
      "available",
      "ready",
      "cooldown",
      "email_required",
      "budget_exhausted",
    ]
  ) {
    const f = fixture(status);
    const response = await feedbackHandler(() => f.gateway, null)(request());
    assert(
      (await response.json()).status ===
        (status === "available" ? "not_configured" : status),
    );
    assert(f.counts().calls === 0 && f.counts().reservations === 0);
  }
});
Deno.test("동시 요청·재조회는 외부 AI 호출이 한 번입니다", async () => {
  const f = fixture();
  const handler = feedbackHandler(() => f.gateway, f.generator);
  await Promise.all(Array.from({ length: 20 }, async () => {
    await (await handler(request())).json();
  }));
  await (await handler(request())).json();
  assert(
    f.counts().calls === 1 && f.counts().reservations === 1 &&
      f.counts().finishes === 1,
  );
});
Deno.test("대회 거리 추천이 있을 때만 피드백에 붙여 저장합니다", async () => {
  for (const recommendation of ["도전해 볼 대회 거리 10km", undefined]) {
    const f = fixture();
    f.gateway.suggestRaceDistance = (owner) => {
      assert(owner === "owner");
      return Promise.resolve(recommendation);
    };
    const handler = feedbackHandler(() => f.gateway, f.generator);
    const first = await (await handler(request())).json();
    const saved = await (await handler(request())).json();
    const expected = recommendation
      ? `러닝 기록을 남기셨습니다.\n\n${recommendation}`
      : "러닝 기록을 남기셨습니다.";
    assert(first.message === expected && saved.message === expected);
    assert(f.counts().calls === 1);
  }
});

Deno.test("대회 거리는 꾸준한 주간 거리와 여러 주의 장거리 기록으로 판단합니다", () => {
  const now = new Date("2026-12-04T12:00:00Z");
  const dayMs = 86400000;
  const history = (distances: number[]) =>
    Array.from({ length: 6 }, (_, week) =>
      distances.map((km, day) => ({
        ended_at: new Date(now.getTime() - (week * 7 + day) * dayMs)
          .toISOString(),
        distance_m: km * 1000,
      }))).flat();
  for (
    const [runs, expected] of [
      [history([4, 2, 2]), "5km"],
      [history([8, 4, 4]), "10km"],
      [history([16, 7, 7]), "하프 마라톤"],
      [history([30, 10, 10]), "풀 마라톤"],
      [history([7, 7, 7]), "5km"],
    ] as const
  ) {
    assert(
      raceDistanceSuggestion(runs, now)?.startsWith(
        `도전해 볼 대회 거리 ${expected}\n`,
      ) === true,
    );
  }
  const good = history([8, 4, 4]);
  assert(raceDistanceSuggestion(good.slice(0, 11), now) === undefined);
  assert(raceDistanceSuggestion(good.slice(3), now) === undefined);
  assert(raceDistanceSuggestion(history([42]), now) === undefined);
  assert(raceDistanceSuggestion(history([2, 2, 2]), now) === undefined);
});
Deno.test("AI 실패는 자동 재호출하지 않고 실패 상태와 다음 시각을 반환합니다", async () => {
  const f = fixture();
  let calls = 0;
  const handler = feedbackHandler(() => f.gateway, {
    async generate() {
      calls++;
      throw new Error("private provider detail");
    },
  });
  const result = await (await handler(request())).json();
  assert(
    result.status === "generation_failed" && result.next_available_at === next,
  );
  await (await handler(request())).json();
  assert(calls === 1 && f.counts().finishes === 1);
});
Deno.test("Gemini 요청은 숫자 요약만 전송하고 도구·자동 재시도를 사용하지 않습니다", async () => {
  let calls = 0;
  const provider = new GeminiFeedback(
    "secret",
    (async (url, options) => {
      calls++;
      assert(
        String(url).endsWith("gemini-3.5-flash-lite:generateContent") &&
          !String(url).includes("secret"),
      );
      const body = JSON.parse(options!.body as string);
      assert(
        body.generationConfig.maxOutputTokens === 2048 &&
          body.generationConfig.candidateCount === 1 && !body.tools,
      );
      assert(body.systemInstruction.parts[0].text.includes("4’50”/km"));
      const data = JSON.parse(body.contents[0].parts[0].text);
      assert(!data.email && !data.current.latitude && !data.user_id);
      return Response.json({
        candidates: [{
          finishReason: "STOP",
          content: {
            parts: [{
              text: JSON.stringify({ message: "러닝 기록을 남기셨습니다." }),
            }],
          },
        }],
        usageMetadata: {
          promptTokenCount: 200,
          candidatesTokenCount: 80,
          thoughtsTokenCount: 20,
        },
      });
    }) as typeof fetch,
  );
  const input = {
    ...summary,
    email: "private@example.com",
    user_id: "secret-id",
    current: { ...summary.current, latitude: 37 },
  };
  const result = await provider.generate(input);
  assert(
    calls === 1 && result.outputTokens === 100 && result.inputTokens === 200,
  );
});
Deno.test("누락·오염된 숫자 요약은 외부 전송하지 않습니다", () => {
  let rejected = false;
  try {
    safeSummary({
      ...summary,
      current: { ...summary.current, distance_m: NaN },
    });
  } catch {
    rejected = true;
  }
  assert(rejected);
});
Deno.test("Gemini 오류·잘린 응답·HTML·빈 응답·대용량 응답은 저장하지 않습니다", async () => {
  const responses = [
    new Response("private", { status: 429 }),
    Response.json({ candidates: [{ finishReason: "MAX_TOKENS" }] }),
    Response.json({
      candidates: [{
        finishReason: "STOP",
        content: { parts: [{ text: '{"message":"<script>위험</script>"}' }] },
      }],
    }),
    Response.json({ candidates: [] }),
    new Response("x".repeat(32769)),
  ];
  for (const response of responses) {
    let calls = 0, rejected = false;
    const provider = new GeminiFeedback(
      "secret",
      (async () => {
        calls++;
        return response;
      }) as typeof fetch,
    );
    try {
      await provider.generate(summary);
    } catch {
      rejected = true;
    }
    assert(rejected && calls === 1);
  }
});

Deno.test("심박 요약은 검증 후 이번 AI 호출에만 전달하며 예약·저장 인자에는 넣지 않습니다", async () => {
  const f = fixture();
  const heart = { average_bpm: 145, max_bpm: 170, sample_count: 30 };
  let received: Summary | undefined;
  const handler = feedbackHandler(() => f.gateway, {
    async generate(input) {
      received = input;
      return {
        message: "평균 심박은 145회/분이었어.",
        inputTokens: 10,
        outputTokens: 10,
      };
    },
  }, true);
  const result = await handler(
    request({ run_id: runId, heart_summary: heart, heart_consent: true }),
  );
  assert(result.status === 200);
  assert(JSON.stringify(received?.heart_summary) === JSON.stringify(heart));
  assert(!summary.heart_summary);
  assert(f.counts().reservations === 1 && f.counts().finishes === 1);
});

Deno.test("요청별 동의가 없는 심박 요약은 예약 전에 거부합니다", async () => {
  const f = fixture();
  const heart = { average_bpm: 145, max_bpm: 170, sample_count: 30 };
  const handler = feedbackHandler(() => f.gateway, null);
  for (
    const body of [
      { run_id: runId, heart_summary: heart },
      { run_id: runId, heart_summary: heart, heart_consent: false },
      { run_id: runId, heart_consent: true },
    ]
  ) {
    const response = await handler(request(body));
    assert(response.status === 400);
    assert((await response.json()).error === "heart_consent_required");
  }
  assert(f.counts().reservations === 0);
});

Deno.test("출시 기본 설정은 동의한 심박 전송도 거부합니다", async () => {
  const f = fixture();
  const response = await feedbackHandler(() => f.gateway, null)(request({
    run_id: runId,
    heart_summary: { average_bpm: 145, max_bpm: 170, sample_count: 30 },
    heart_consent: true,
  }));
  assert(response.status === 403);
  assert((await response.json()).error === "heart_sharing_disabled");
  assert(f.counts().reservations === 0);
});

Deno.test("잘못된 심박·원시 자료·기기명·추가 필드는 예산 예약과 AI 호출 전에 거부합니다", async () => {
  const heart = { average_bpm: 145, max_bpm: 170, sample_count: 30 };
  for (
    const invalid of [
      null,
      [],
      "145",
      {},
      { ...heart, average_bpm: 0 },
      { ...heart, average_bpm: 180 },
      { ...heart, average_bpm: 145.5 },
      { ...heart, max_bpm: 1001 },
      { ...heart, sample_count: 0 },
      { ...heart, sample_count: 100000001 },
      { ...heart, samples: [145] },
      { ...heart, device_name: "개인 워치" },
    ]
  ) {
    const f = fixture();
    const result = await feedbackHandler(() => f.gateway, f.generator, true)(
      request({ run_id: runId, heart_summary: invalid, heart_consent: true }),
    );
    assert(result.status === 400);
    assert(f.counts().reservations === 0 && f.counts().calls === 0);
  }
});

Deno.test("심박을 포함한 생성도 숫자만 전송하며 객관적 분석과 심박 해석 한계를 지시합니다", async () => {
  const heart = { average_bpm: 145, max_bpm: 170, sample_count: 30 };
  const provider = new GeminiFeedback(
    "secret",
    (async (_, options) => {
      const body = JSON.parse(options!.body as string);
      const input = JSON.parse(body.contents[0].parts[0].text);
      assert(JSON.stringify(input.heart_summary) === JSON.stringify(heart));
      const instruction = body.systemInstruction.parts[0].text;
      assert(instruction.includes("반말") && instruction.includes("150자"));
      assert(
        instruction.includes("냉정하고 객관적인") &&
          instruction.includes("서술형"),
      );
      assert(
        instruction.includes("수치 비교 → 근거 있는 해석 → 개선 행동 하나"),
      );
      assert(instruction.includes("다음에 할 행동과 확인할 지표"));
      assert(instruction.includes("구간 자료가 없을 때"));
      assert(instruction.includes("훈련량·속도·심박 목표를 임의로 처방"));
      assert(
        instruction.includes(
          "합산 요약으로 연속 향상이나 악화 추세를 주장하지 마",
        ),
      );
      assert(
        instruction.includes("일시 정지") &&
          instruction.includes("안전성을 판단하지 마"),
      );
      return Response.json({
        candidates: [{
          finishReason: "STOP",
          content: {
            parts: [{
              text: JSON.stringify({
                message:
                  "평균 심박은 145회/분이다. 심박 요약만으로 운동 강도는 판단할 수 없다. 다음 기록에는 느낀 힘듦도 기록해 평균 심박과 함께 비교해야 한다.",
              }),
            }],
          },
        }],
        usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 10 },
      });
    }) as typeof fetch,
  );
  const result = await provider.generate({ ...summary, heart_summary: heart });
  assert(result.message.includes("145"));
});

Deno.test("200자를 넘는 새 피드백은 잘라 저장하지 않고 거부합니다", async () => {
  const provider = new GeminiFeedback(
    "secret",
    (async () =>
      Response.json({
        candidates: [{
          finishReason: "STOP",
          content: {
            parts: [{ text: JSON.stringify({ message: "가".repeat(201) }) }],
          },
        }],
        usageMetadata: { promptTokenCount: 10, candidatesTokenCount: 10 },
      })) as typeof fetch,
  );
  let rejected = false;
  try {
    await provider.generate(summary);
  } catch {
    rejected = true;
  }
  assert(rejected);
});

Deno.test("비교 차이는 이전 평균 거리·합산 페이스 기준으로 계산하고 누락값은 추정하지 않습니다", () => {
  const input = {
    ...summary,
    previous: {
      ...summary.previous,
      count: 5,
      average_distance_m: 2500,
      pace_seconds_per_km: 410,
    },
  };
  const result = feedbackComparison(input);
  assert(result.distance_difference_m === 500);
  assert(result.pace_difference_seconds_per_km === -10);
  const missing = feedbackComparison(summary);
  assert(
    missing.distance_difference_m === null &&
      missing.pace_difference_seconds_per_km === null,
  );
  const same = feedbackComparison({
    ...input,
    previous: {
      ...input.previous,
      average_distance_m: 3000,
      pace_seconds_per_km: 400,
    },
  });
  assert(
    same.distance_difference_m === 0 &&
      same.pace_difference_seconds_per_km === 0,
  );
  const slower = feedbackComparison({
    ...input,
    previous: {
      ...input.previous,
      average_distance_m: null,
      pace_seconds_per_km: 390,
    },
  });
  assert(
    slower.distance_difference_m === null &&
      slower.pace_difference_seconds_per_km === 10,
  );
});

Deno.test("실패 이유 코드와 응답 상태를 로그용으로 남기고 모델은 바꿀 수 있습니다", async () => {
  let url = "";
  const provider = new GeminiFeedback(
    "secret",
    (async (target) => {
      url = String(target);
      return new Response("not found", { status: 404 });
    }) as typeof fetch,
    "gemini-custom",
  );
  let failure = "";
  try {
    await provider.generate(summary);
  } catch (error) {
    failure = describeFailure(error);
  }
  assert(url.includes("/models/gemini-custom:generateContent"));
  assert(failure === "provider_unavailable (status 404)");
  assert(!failure.includes("secret"));
});
