const gameService = require("../services/gameService");

/**
 * 시뮬레이션 시작 컨트롤러
 */
exports.startSimulation = async (req, res) => {
  try {
    const { gameId } = req.params; 

    // 입력값 검증: gameId를 숫자로 변환 (DB의 SERIAL/Integer 타입 대응)
    const numericGameId = parseInt(gameId);
    if (isNaN(numericGameId)) {
      return res.status(400).json({ success: false, message: "유효한 gameId(숫자)가 필요합니다." });
    }

    // 서비스 호출
    const result = await gameService.startSimulation(numericGameId);

    res.status(200).json({
      success: true,
      message: "시뮬레이션이 성공적으로 시작되었습니다.",
      data: result
    });
  } catch (error) {
    console.error("Simulation Controller Error:", error);
    res.status(500).json({
      success: false,
      message: "시뮬레이션 시작 실패",
      error: error.message
    });
  }
};

/**
 * 경기 상태 조회 컨트롤러
 */
exports.getGameStatus = async (req, res) => {
  try {
    const { gameId } = req.params;
    const status = await gameService.getGameStatus(gameId);

    if (!status) {
      return res.status(404).json({ success: false, message: "경기를 찾을 수 없습니다." });
    }

    res.json({ success: true, data: status });
  } catch (error) {
    res.status(500).json({ success: false, error: error.message });
  }
};

/**
 * 날짜별 경기 목록 조회 컨트롤러 (scheduled/live/final/canceled 전부)
 */
exports.getGamesByDate = async (req, res) => {
  try {
    const { date } = req.params;
    const games = await gameService.getGamesByDate(date);
    res.json({ success: true, data: games });
  } catch (error) {
    res.status(500).json({ success: false, error: error.message });
  }
};

/**
 * 날짜별 일괄 시뮬레이션 시작 컨트롤러
 * - 그 날짜의 경기 중 status가 'canceled'가 아닌 것들을 순서대로 시작한다.
 * - 이미 'live'인 것도 건너뛴다 (중복 시작 방지).
 * - 'final'(과거 기록 데이터라 기본이 final)도 데모 목적으로 다시 시작 가능.
 */
exports.startDaySimulation = async (req, res) => {
  try {
    const { date } = req.params;
    const games = await gameService.getGamesByDate(date);

    const startable = games.filter((g) => g.status !== "canceled" && g.status !== "live");
    const skippedCanceled = games.filter((g) => g.status === "canceled").length;
    const skippedLive = games.filter((g) => g.status === "live").length;

    const started = [];
    const failed = [];

    for (const g of startable) {
      try {
        await gameService.startSimulation(g.game_id);
        started.push(g.game_id);
      } catch (err) {
        console.error(`날짜별 시뮬레이션 - game ${g.game_id} 시작 실패:`, err.message);
        failed.push({ gameId: g.game_id, message: err.message });
      }
    }

    res.status(200).json({
      success: true,
      message: `${started.length}개 경기 시작 (우천취소 ${skippedCanceled}개, 이미 진행 중 ${skippedLive}개 제외)`,
      data: { date, started, failed },
    });
  } catch (error) {
    console.error("Day Simulation Controller Error:", error);
    res.status(500).json({
      success: false,
      message: "날짜별 시뮬레이션 시작 실패",
      error: error.message,
    });
  }
};