// src/components/ErrorState.jsx
// 에러 종류(kind)에 따라 사용자에게 다른 안내를 보여준다.
//   network : 서버에 도달하지 못함  -> 연결 확인 + 재시도
//   server  : 5xx                  -> 일시적 문제, 잠시 후 재시도
//   client  : 4xx                  -> 재시도해도 결과가 같으므로 재시도 버튼 대신 서버 메시지/다른 행동 안내
//
// gameApi.js의 ApiError에 kind 필드가 붙는다는 전제 (4차 작업 1단계).
//
// 사용 예:
//   <ErrorState error={loadError} onRetry={reload} />
//   <ErrorState error={err} title="투표가 마감됐어요"
//     action={{ label: '랭킹 보러 가기', onClick: () => navigate(...) }} />

import "./states.css";

const PRESETS = {
  network: {
    title: "서버에 연결할 수 없어요",
    description: "인터넷 연결이나 서버 상태를 확인한 뒤 다시 시도해 주세요.",
    retryable: true,
  },
  server: {
    title: "서버에 일시적인 문제가 생겼어요",
    description: "잠시 후 다시 시도해 주세요.",
    retryable: true,
  },
  client: {
    title: "요청을 처리할 수 없어요",
    description: null, // 서버가 준 메시지를 그대로 사용
    retryable: false,
  },
  unknown: {
    title: "문제가 발생했어요",
    description: "잠시 후 다시 시도해 주세요.",
    retryable: true,
  },
};

export default function ErrorState({
  error,
  title,
  description,
  onRetry,
  action,
}) {
  const kind = error?.kind && PRESETS[error.kind] ? error.kind : "unknown";
  const preset = PRESETS[kind];

  const finalTitle = title ?? preset.title;
  const finalDescription =
    description ??
    preset.description ??
    error?.message ??
    "요청 내용을 확인해 주세요.";
  const showRetry = Boolean(onRetry) && preset.retryable;

  return (
    <div
      className={`state-box state-box--error state-box--${kind}`}
      role="alert"
    >
      <div className="state-box__icon" aria-hidden="true">
        {kind === "network" ? "⚡" : "!"}
      </div>
      <p className="state-box__title">{finalTitle}</p>
      {finalDescription && (
        <p className="state-box__desc">{finalDescription}</p>
      )}

      <div className="state-box__actions">
        {showRetry && (
          <button type="button" className="state-btn" onClick={onRetry}>
            다시 시도
          </button>
        )}
        {action && (
          <button
            type="button"
            className="state-btn state-btn--primary"
            onClick={action.onClick}
          >
            {action.label}
          </button>
        )}
      </div>

      {/* status가 0(네트워크 실패)일 때 `0 && ...`이 화면에 "0"을 그리지 않도록 불리언으로 비교 */}
      {import.meta.env.DEV &&
        Boolean(error) &&
        (error.status > 0 || Boolean(error.code)) && (
          <p className="state-box__debug">
            {error.status > 0 ? `${error.status} ` : ""}
            {error.code ?? ""}
          </p>
        )}
    </div>
  );
}
