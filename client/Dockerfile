# client/Dockerfile — 초안 (docker-compose.yml 편입은 유종호 님과 협의 후)
#
# 1단계(build): Node로 Vite 프로덕션 빌드 -> /app/dist 에 정적 파일 생성
# 2단계(serve): nginx가 dist만 서빙. 최종 이미지에 node_modules·소스가 들어가지 않아 가볍다.
#
# 로컬 확인 (80번 포트는 XAMPP와 겹칠 수 있어서 8080 사용):
#   cd client
#   docker build -t kbo-pulse-client .
#   docker run --rm -p 8080:80 kbo-pulse-client
#   -> http://localhost:8080

# ---------- 1단계: 빌드 ----------
    FROM node:20-alpine AS build
    WORKDIR /app
    
    # 의존성 먼저 복사 -> 소스만 바뀌었을 땐 npm ci 레이어를 캐시로 재사용
    COPY package.json package-lock.json ./
    RUN npm ci
    
    COPY . .
    
    # API 주소는 빌드 시점에 번들에 박힌다. 같은 도메인의 nginx가 /api를 서버로 넘겨주는 구성이 기본값.
    ARG VITE_API_BASE_URL=/api
    ENV VITE_API_BASE_URL=$VITE_API_BASE_URL
    # 목 모드가 실수로 켜진 채 배포되지 않도록 명시적으로 끈다.
    ENV VITE_USE_MOCK=false
    
    RUN npm run build
    
    # ---------- 2단계: 서빙 ----------
    FROM nginx:1.27-alpine
    COPY nginx.conf /etc/nginx/conf.d/default.conf
    COPY --from=build /app/dist /usr/share/nginx/html
    EXPOSE 80