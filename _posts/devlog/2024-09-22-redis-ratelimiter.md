---
title: "2024.09.22-ratelimiter"
excerpt: "redis를 이용한 분산환경에서의 ratelimiter 구현하기"

categories:
  - dev_log

tags:
  - dev_log
---

여러 서비스에서 사용하는 공통의 서비스를 제공해야 하는 경우가 생겼습니다. 해당 서비스는 특정량의 요청수를 제공해야 하지만 반대로 부하가 너무 몰릴 경우 서버의 자원을 위해 요청을 차단하는 기능이 필요했습니다.
이러한 문제를 해결하기 위해 처리율 제한기 (ratelimiter)를 고안하였으며, redisson을 이용하여 구현한 예제를 소개합니다.

## ratelimiter란?

ratelimiter는 클라이언트 또는 서비스가 보내는 트래픽의 처리율을 제어하기 위한 장치입니다.
http의 경우 429 상태코드등을 통해([429 too many request](https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/429)) 특정 기간 내에
전송되는 요청 횟수등을 제한하는 방식으로 구현합니다. ratelimiter를 구현하게 되면 아래와 같은 장점을 얻을 수 있습니다.

- **보안 측면:**<br>
  특정 IP나 클라이언트가 과도한 요청을 보내더라도 일정 처리율만 허용하므로, 서버 전체가 마비되는 것을 예방할 수 있음.

- **비용 관리:**<br>
  외부 유료 API나 클라우드 서비스 연동 시 과도한 호출을 막아, 불필요한 비용 지출을 방지할 수 있음.

- **안정성 확보:**<br>
  요청이 몰릴 때도 일정한 처리량만 허용하므로, 서버 리소스(CPU, 메모리, DB 커넥션 등)를 안정적으로 보호할 수 있음.

- **사용자 경험 개선 불필요한 반복 요청 차단:** <br>
  실수나 버그로 인한 클라이언트의 무한 요청을 막아, 다른 정상 사용자들의 서비스 이용 경험을 해치지 않게 함.

## architecture

ratelimiter는 사용방식 및 요구조건에 따라 다양한 방식으로 구현할 수 있습니다만 크게 3가지 방식으로 구성을 합니다.

<img src="{{site.baseurl}}/assets/img/ratelimiter-architecture.png">


**client 에서 요청 제한:**<br>
이론상 가능할뿐이지 권장되는 방법은 아닙니다. 클라이언트에서 요청시 위변조가 가능하며 통제가 어려울 수 있습니다.

**server 에서 요청 제한:**<br>
서버측에 처리율을 두는 것은 매우 일반적인 방법입니다. 다만 이럴 경우 application의 자원을 사용할 수 있으며 데이터 동기화 또는 배포등에 영향을 받을 수 있습니다.

**미들웨어에서 요청 제한:**<br>
application과 완전하게 분리해서 사용하는 방법으로 가장 간단하면서 유연한 방법입니다. 이미 상용 서비스등에서 많이 접할 수 있으며 api gateway라는 형태로 인증, 인가, 처리율 제한기등을 한번에
제공합니다. ([aws](https://docs.aws.amazon.com/apigateway/latest/developerguide/api-gateway-request-throttling.html), [azure](https://learn.microsoft.com/en-us/azure/api-management/rate-limit-policy))

## algorithm

ratelimter를 구현하는 방법으로 여러가지 알고리즘이 이미 존재하며 각기 다른 장단점을 가지고 있습니다.

### Token bucket

```mermaid
sequenceDiagram
    participant Client
    participant Server
    participant Bucket
    participant Refiller

    loop every Δt
        Refiller ->> Bucket: add tokens (max B)
    end

    Client ->> Server: request
    Server ->> Bucket: tryConsume(1)
    alt token available
        Bucket -->> Server: success
        Server -->> Client: 200 OK
    else empty
        Bucket -->> Server: fail
        Server -->> Client: 429 Too Many Requests
    end
```

- Refiller: 주기적으로 버킷에 토큰을 보충하는 역할
- Bucket: 토큰이 저장되는 곳, 최대 B개까지 담을 수 있음
- Client: 요청을 보내는 사용자/서비스
- Gateway: 요청을 받아서 토큰을 확인 후 처리하는 게이트
- Loop every Δt: Δt 간격마다 토큰이 리필됨
- 200 OK: 토큰이 있으면 요청 허용
- 429 Too Many Requests: 토큰이 없으면 요청 거부

버킷에 토큰이 채워지고 요청이 있을때 마다 소비하는 방식으로 동작합니다.
버킷은 일정한 개수의 토큰을 담으며 소비시 주기적으로 채워집니다.
최대 토근 개수가 정해져있으면 초과하는 토큰은 버려집니다.

### Leak bucket

```mermaid
sequenceDiagram
    participant Client
    participant Server
    participant Bucket
%% 클라이언트는 서버로 요청 전송
    Client ->> Server: send request
%% 서버는 버킷에 적재 시도
    alt if bucket has space
        Server ->> Bucket: enqueue request
        Bucket ->> Server: success
        Server ->> Client: 200 OK (process result)
    else if bucket full
        Server ->> Bucket: enqueue request
        Bucket -->> Server: overflow
        Server -->> Client: 429 Too Many Requests (drop)
    end
```

- Client: 서버에 요청을 보내는 사용자/서비스
- Server: 요청을 직접 처리하지 않고 먼저 버킷에 적재
- Bucket: 요청이 임시 저장되는 큐(용량 제한 있음)
- if bucket has space: 버킷에 여유가 있으면 요청을 성공적으로 저장
- 200 OK: 요청이 정상적으로 수용됨을 클라이언트에 알림
- if bucket full: 버킷이 가득 차면 새 요청을 저장하지 못함
- overflow: 버킷이 초과 상태임을 서버에 알림
- 429 Too Many Requests: 서버가 클라이언트 요청을 거부하고 반환하는 응답

정해진 속도로만 요청을 처리할 수 있도록 조절하는 방식입니다. 주로 queue를 사용하며 요청량을 제어하며 queue의 사이즈를 벗어난 요청은 취소됩니다.
요청량의 제어보단 Burst를 허용하지 않고 일정한 요청을 위한 방법이라 보는게 더 적절합니다. queue를 사용해서 요청량을 제어하기 때문에 요청이 밀릴시 다른 요청이 전부 밀릴 수 있음에 주의해야 합니다.

### Sliding window counter

고정된 시간마다 요청 개수를 카운트하는 방식이며 허용량을 초과하면 요청이 거부됩니다. 구현이 쉽고 간편하지만 윈도우 경계 문제를 조심해야 합니다.
요청이 균등하지 않고 윈도우 끝에서 요청이 몰릴 경우 문제가 발생할 수 있습니다.

```mermaid
sequenceDiagram
    participant Client
    participant Server
    participant Counter
%% 클라이언트 요청
    Client ->> Server: send request
%% 서버는 현재 윈도우의 카운터 확인
    Server ->> Counter: check count

    alt if count < limit
        Counter ->> Counter: increment
        Server -->> Client: 200 OK
    else if count >= limit
        Server -->> Client: 429 Too Many Requests
    end

%% 새로운 윈도우 시작 시 카운터 리셋
    Note over Counter: reset count at each time window
```

- Client: 요청을 보내는 사용자/서비스
- Server: 요청을 받아서 카운터 확인 후 허용/거부 결정
- Counter: 현재 윈도우 내 요청 수를 기록하는 카운터
- if count < limit: 요청 수가 허용 범위 이하면 카운터를 증가시키고 200 응답
- if count ≥ limit: 요청이 초과하면 서버가 429 응답 반환
- reset count: 새로운 윈도우가 시작될 때 카운터가 초기화됨

### 알고리즘별 특징

| 비교 항목               | **토큰 버킷 (Token Bucket)**                       | **누출 버킷 (Leaky Bucket)**     | **슬라이딩 윈도우 카운터 (Sliding window Counter)** |
|---------------------|------------------------------------------------|------------------------------|-------------------------------------------|
| **기본 개념**           | 일정한 속도로 토큰을 충전하고, 요청 시 토큰을 소모                  | 요청을 큐에 저장하고 일정한 속도로 처리       | 고정된 시간(윈도우)마다 요청 개수를 카운트                  |
| **버스트(Burst) 허용**   | 가능 가능 (토큰이 쌓이면 빠르게 처리 가능)                       | 불가능 불가능 (요청은 항상 일정한 속도로 처리됨)   | 불가능 불가능 (윈도우 끝에서 순간적으로 몰릴 수 있음)             |
| **요청 제한 방식**        | 토큰이 있을 때만 요청 허용                                | 처리 속도에 맞춰 요청을 일정하게 배출        | 특정 시간 윈도우 내 요청 개수 제한                      |
| **속도 제어**           | 가능 가능 (토큰 충전 속도 조절 가능)                          | 가능 가능 (고정 속도로만 처리)            | 불가능 불가능 (윈도우 끝에서 요청 폭증 가능)                  |
| **QPS(초당 요청 수) 보장** | 불가능 보장하지 않음 (토큰이 있으면 빠르게 처리됨)                    | 가능 보장됨 (고정된 속도로 요청 처리)        | 불가능 보장하지 않음 (윈도우 내부에서는 변동 가능)               |
| **초과 요청 처리**        | 토큰이 없으면 요청 거부                                  | 큐가 가득 차면 요청 거부               | 윈도우 초과 시 요청 거부                            |
| **적합한 환경**          | API Rate Limiting, QoS 트래픽 제어 (Burst 허용 필요할 때) | 네트워크 QoS, 일정한 속도로 처리해야 하는 경우 | API 요청 제한 (초당 X개 제한 같은 경우)                |
| **단점**              | 초과 요청은 즉시 차단됨 (유연성이 부족할 수 있음)                  | 요청이 오래 걸리면 시스템 전체가 느려질 수 있음  | 윈도우 끝에서 갑자기 요청이 몰릴 위험 (Burst 문제)          |

### 결론?

| 필요 조건                                     | **추천 알고리즘**                               |
|-------------------------------------------|-------------------------------------------|
| **Burst 트래픽을 허용하면서도 요청을 제한해야 한다**         | **토큰 버킷 (Token Bucket)**                  |
| **네트워크 QoS, 일정한 속도로 요청을 처리해야 한다**         | **누출 버킷 (Leaky Bucket)**                  |
| **API 요청을 정확하게 제한해야 한다 (예: 초당 X개 요청 가능)** | **슬라이딩 윈도우 카운터 (Sliding Window Counter)** |

## redisson으로 구현하는 ratelimiter

회사에서 사용할때는 아래 3가지 조건을 충족해야 했고

1. 처리율을 동적으로 설정할 수 있다.
2. 분산 시스템 환경에서 사용할 수 있다.
3. 요청에 대한 추적이 가능해야 한다.

여러 라이브러리를([resilience4j](https://resilience4j.readme.io/docs/ratelimiter), [bucket4j](https://github.com/bucket4j/bucket4j))
조사한 결과 [redisson](https://redisson.pro/glossary/rate-limiter.html)에서 제공하는 ratelimiter를 사용하기로 했습니다.

본 예제에선 redissonClient를 사용하여 위 조건을 충족하는 [ratelimiter](https://www.javadoc.io/doc/org.redisson/redisson/latest/org/redisson/api/RRateLimiter.html)를 구현하는 예제를 소개합니다.

```kotlin
@RestController
class LateLimitController(
    private val redissonClient: RedissonClient,
) {
    private val ratelimiter = redissonClient.getRateLimiter("myLateLimiter") // ... (1)
        .also {
            // ... (2)
            it.trySetRate(RateType.OVERALL, 10, 1, RateIntervalUnit.MINUTES) 
        }

    @GetMapping("/")
    fun request(): ResponseEntity<String> {
        if (ratelimiter.tryAcquire()) { // ...(3)
            // Do business logic
        } else {
            // ... (4)
            return ResponseEntity.status(HttpStatus.TOO_MANY_REQUESTS)
                .header("Retry-After", "60")
                .header("X-RateLimit-Limit", ratelimiter.config.rate.toString())
                .header("X-RateLimit-Remaining", ratelimiter.availablePermits().toString())
                .body("")
        }

        return ResponseEntity.ok(UUID.randomUUID().toString())
    }

    @PutMapping("/")
    fun changeConfig(
        rateType: RateType,
        rate: Long,
        rateInterval: Long,
        rateIntervalUnit: RateIntervalUnit
    ): ResponseEntity<String> {
        // ... (5)
        ratelimiter.setRate(rateType, rate, rateInterval, rateIntervalUnit)
        return ResponseEntity.ok(ratelimiter.config.toString())
    }
}
```

- (1): ratelimiter를 생성하는 코드. Redis에 아직 없을 때만 생성.
- (2): 옵션을 설정하는 함수. Type를 통해 버킷을 클라이언트로 할지 아니면 전역적으로 할지 (MSA 환경) 설정 trySetRate는 이미 설정이 있는 경우 무시됨
- (3): token 획득시도 하며 성공시 true 반환
- (4): 실패시 429를 반환하며 retry-after 같은 헤더를 통해 클라이언트에게 힌트를 제공
- (5): 버킷의 옵션을 변경하는 함수. 운영중인 서비스의 제한기를 변경하기 때문에 주의 필요


<img src="{{site.baseurl}}/assets/img/20240922/1.png">

<img src="{{site.baseurl}}/assets/img/20240922/2.png">

<img src="{{site.baseurl}}/assets/img/20240922/3.png">
