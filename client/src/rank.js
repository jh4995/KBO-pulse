// src/rank.js
// [6차] 동률 순위 계산 — 스포츠 순위표와 같은 방식(1, 2, 2, 4)
//   값이 같으면 같은 순위를 주고, 다음 순위는 동률 인원만큼 건너뛴다.
//   예) 34, 33, 32, 32, 32, 31 -> 1, 2, 3, 3, 3, 6
// 목록은 이미 정렬된 상태(서버가 정렬해서 내려줌)라고 가정한다.

export function competitionRanks(values) {
    const ranks = [];
    values.forEach((value, i) => {
      if (i > 0 && value === values[i - 1]) {
        ranks.push(ranks[i - 1]);
      } else {
        ranks.push(i + 1);
      }
    });
    return ranks;
  }
  
  // 같은 순위가 둘 이상인지 (화면에 "공동" 표시용)
  export function isTied(ranks, i) {
    return ranks[i] === ranks[i - 1] || ranks[i] === ranks[i + 1];
  }