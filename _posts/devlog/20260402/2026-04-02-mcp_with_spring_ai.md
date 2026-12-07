---
title: "Spring AI를 이용한 MCP 개발 후기 (2026.04.02)"
excerpt: "나도 해본다 MCP"

categories:
  - dev_log
---

사내 검색 서비스를 연동하는 KakaoGPT MCP 프로젝트를 진행했습니다.
해당 기능을 통해 GPT를 이용하여 올리브영에서 판매하는 다양한 제품을 검색 가능합니다.
가격, 할인 조건 등을 통한 필터링이 가능하며 리뷰 등을 통한 벡터 검색도 지원합니다.

![Oliveyoung MCP](/assets/img/20260402/kakao-gpt-oliveyoung.png){: .align-center}

한 달 남짓한 기간 동안 작업을 했고 Spring AI를 통해 프로젝트를 구성했는데요.
이때 고려했던 다양한 내용들을 간단하게 정리해봅니다.

## MCP
MCP는 Model Context Protocol의 약자입니다.
2024년 11월 앤트로픽에서 최초로 공개한 개념입니다.
AI 모델과 외부 데이터를 연결 시 개별적인 코드가 아닌 프로토콜의 개념으로 연동하는 것을 의미합니다.
이후 업계 전반의 표준으로 자리 잡았습니다.

{% include link-card.html url="https://claude.com/docs/connectors/building/mcp" title="Claude MCP" %}

## Spring AI

Spring 진영에서도 AI의 흐름에 맞춰 쉽게 통합할 수 있는 프로젝트를 진행 중에 있습니다.
Spring AI 모듈이 존재하며 chat, MCP 등을 application에서 처리할 수 있는 다양한 인터페이스를 제공하고 있습니다.

![Spring ai](/assets/img/20260402/spring-ai.png){: .align-center}
{% include link-card.html url="https://spring.io/projects/spring-ai#support" title="Spring AI MCP" %}

기존 검색 서비스가 Spring 기반이라, 같은 생태계에서 MCP를 붙일 수 있는 Spring AI를 선택했습니다.

Spring AI는 현재 초창기를 지나고 있어 성숙도가 높진 않아 매우 빠르게 버전업이 진행되고 있으며, 최소 스펙은 아래와 같습니다.
- JDK 17 이상
- Spring Boot 3.x 이상

artifact는 `org.springframework.ai`이며 `spring-ai-bom`을 사용하여 AI 패키지의 의존성 관리를 할 수 있습니다.

```gradle
dependencies {
    implementation platform("org.springframework.ai:spring-ai-bom:1.1.4")

    // bom이 버전을 관리하므로 생략
    implementation("org.springframework.ai:spring-ai-starter-mcp-server-webmvc")
}
```

### Transports

Spring AI에서는 아래와 같은 형태로 통신 방법을 지정해야 합니다.
참고로 MCP 스펙에 정의된 전송 방식은 STDIO와 Streamable HTTP이며, Stateless는 Streamable HTTP를 상태 없이 사용하는 Spring AI의 설정입니다.

| 구분 | STDIO (Standard I/O) | SSE (Server-Sent Events) | Stateless (HTTP/REST) |
|---|:---|:---|:---|
|**연결 위치**| local | remote | remote |
|**통신 방식**| 프로세스 간 통신 | HTTP 스트리밍 | 단발성 HTTP 요청 |
|**상태 유지**| stateful | stateful | stateless |

<div class="notice--info" markdown="1">
**수정)** MCP 스펙 [2025-03-26](https://modelcontextprotocol.io/specification/2025-03-26/basic/transports) 버전부터 HTTP+SSE 전송 방식은 deprecated 되었고, Streamable HTTP로 대체되었습니다.
</div>

간단하게 설명하면 claude 에서 MCP 를 실행하는 방법은 STDIO, 클라이언트에서 직접 Http 통신을 한다면 SSE 또는 stateless 라고 이해하면 좋습니다.

SSE와 Stateless는 HTTP 요청을 처리하는 방식의 차이입니다.
SSE는 연결을 유지한 채 서버가 이벤트를 스트리밍으로 내려주고, Stateless는 REST API처럼 요청 하나에 응답 하나로 끝난다고 이해하면 쉽습니다.

저희는 비동기 응답이 필요 없는 단발성 요청이었기 때문에, SSE 대신 Stateless 방식으로 처리했습니다.

Spring AI에서는 properties를 통해 간단하게 설정 가능합니다.

```yaml
spring:
  ai:
    mcp:
      server:
        protocol: stateless
```

McpServerProperties.java를 통해서도 확인 가능하며 기본값은 SSE입니다.

![mcpserverproperties](/assets/img/20260402/mcpserverproperties.png)

### Sync vs Async

Spring AI를 이용하면 비동기 처리도 손쉽게 가능합니다.
저희는 비동기가 필요하지 않아 sync로 처리했습니다.

먼저 서버 스택에 맞는 starter를 고릅니다. 서블릿 기반이면 WebMVC, 리액티브 기반이면 WebFlux입니다.

```gradle
// WebMVC
implementation("org.springframework.ai:spring-ai-starter-mcp-server-webmvc")

// WebFlux
implementation("org.springframework.ai:spring-ai-starter-mcp-server-webflux")
```

비동기로 처리하려면 properties에서 type을 async로 바꿔줍니다.

```yaml
spring:
  ai:
    mcp:
      server:
        type: async # 기본값은 sync
```

이후 반환 값을 flux 또는 mono로 처리합니다.

```kotlin
@McpTool 
fun getUUID(): Mono<String> {
  return Mono.just(UUID.randomUUID().toString())
}
```

### Logging

MCP 를 사용한다 하더라도 AI 가 잘 인지하지 못하고 잘못된 파라미터를 호출하는 등의 작동을 할 경우가 있고 때로는 application의 에러 처리를 해야 할 경우가 있습니다.
문제는 `@ControllerAdvice` 같은 것이 없어 에러를 잡기 쉽지 않습니다.
이런 부분을 처리하기 위해선 logging filter를 작성하면 도움이 될 수 있습니다.

```kotlin
@Configuration
@Conditional(EnabledStatelessServerCondition::class)
class McpLoggingConfiguration(
    private val objectMapper: ObjectMapper,
    private val streamableHttpProperties: McpServerStreamableHttpProperties,
) {

    @Bean
    fun mcpRequestLoggingFilter(): FilterRegistrationBean<out Filter> =
        FilterRegistrationBean(McpRequestLoggingFilter(objectMapper)).apply {
            addUrlPatterns("${streamableHttpProperties.mcpEndpoint}/*")
        }

    private class McpRequestLoggingFilter(
        private val objectMapper: ObjectMapper,
    ) : OncePerRequestFilter() {

        override fun doFilterInternal(
            request: HttpServletRequest,
            response: HttpServletResponse,
            filterChain: FilterChain,
        ) {
            val cachedRequest = ContentCachingRequestWrapper(request)
            val cachedResponse = ContentCachingResponseWrapper(response)

            try {
                filterChain.doFilter(cachedRequest, cachedResponse)
            } finally {
                // copyBodyToResponse()가 버퍼를 비우므로 반드시 먼저 읽는다
                val requestBody = cachedRequest.contentAsByteArray.toTruncatedString()
                val responseBody =
                    cachedResponse.contentAsByteArray.toTruncatedString()
                val status = cachedResponse.status

                cachedResponse.copyBodyToResponse()

                // 로깅이 실패해도 응답에는 영향이 없도록
                runCatching {
                    logIfError(request.requestURI, status, requestBody, responseBody)
                }
                    .onFailure { log.warn("MCP 요청 로깅 중 오류", it) }
            }
        }

        private fun logIfError(
            uri: String,
            status: Int,
            requestBody: String,
            responseBody: String,
        ) {
            when {
                status >= 400 -> log.error(
                    "[MCP HTTP Error] status={} uri={} request={} response={}",
                    status, uri, requestBody, responseBody,
                )
                responseBody.isNotEmpty() ->
                    logJsonRpcError(requestBody, responseBody)
            }
        }

        private fun logJsonRpcError(requestBody: String, responseBody: String) {
            val root = runCatching { objectMapper.readTree(responseBody) }.getOrElse {
                log.warn("Not a standard JSON-RPC response: {}", it.message)
                return
            }

            // (1) 프로토콜 수준 에러
            root.get("error")?.let { error ->
                log.error(
                    "[MCP JSON-RPC Error] code={} message={} request={}",
                    error.path("code").asInt(),
                    error.path("message").asText(),
                    requestBody,
                )
            }

            // (2) 툴 실행 에러 (result.isError = true)
            if (root.path("result").path("isError").asBoolean(false)) {
                log.error(
                    "[MCP Tool Error] response={} request={}",
                    responseBody, requestBody,
                )
            }
        }

        private fun ByteArray.toTruncatedString(): String {
            val text = toString(Charsets.UTF_8)
            return if (text.length <= MAX_LOG_LENGTH) text
            else "${text.take(MAX_LOG_LENGTH)} ...[TRUNCATED, total $size bytes]"
        }

        companion object {
            private const val MAX_LOG_LENGTH = 2000
            private val log =
                LoggerFactory.getLogger(McpRequestLoggingFilter::class.java)
        }
    }
}
```

- (1): application에서 발생한 에러가 아니라 프로토콜 자체에서 문제가 발생한 경우
- (2): application에서 에러가 발생한 경우

이런 게 가능한 이유는? MCP 요청도 특별한 내용이 아니라 결국 일반적인 HTTP 요청이기 때문입니다.
따라서, servlet container를 거쳐 일반적인 servlet 처럼 작동하기 때문에 servlet filter로 전/후 후킹이 가능합니다.

만약 인증을 넣고 싶다면? Spring Security를 이용하여 해당 endpoint를 처리하여 작업이 가능합니다.

### Meta 데이터 사용해보기

저희는 요청 추적과 통계 활용을 위해 클라이언트가 함께 보내는 정보가 필요했습니다.
호출자에서 전달하는 추가적인 정보를 `McpMeta` 라는 객체를 이용하여 추적할 수 있습니다.
McpMeta는 통신 Header와 비슷한 내용으로 인지하면 좋습니다.
`@McpTool` annotation을 붙인 함수에서 `McpMeta` 파라미터를 선언하면 Spring AI에서 자동으로 넣어줍니다.

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "tools/call",
  "params": {
    "name": "generate_uuids",
    "arguments": { "count": 3 },
    "_meta": { "requestId": "req-7f3a9c" }
  }
}
```

클라이언트가 이런 식으로 서버를 호출한다면

```kotlin
fun generateUuids(
    @McpToolParam(required = true, description = "Number of UUIDs to generate")
    count: Int,
    mcpMeta: McpMeta, // 클라이언트가 _meta에 넣어 보낸 값을 프레임워크가 주입
): McpSchema.CallToolResult {
    val requestId = mcpMeta.get("requestId") as? String ?: "unknown"
    logger.info("[{}] requestId={} count={}", TOOL_NAME, requestId, count)

    return mcpSuccess(UuidToolResponse(List(count) { UUID.randomUUID().toString() }))
}
```

위와 같은 형식으로 하여 Meta 데이터를 추출할 수 있습니다.

{% include link-card.html url="https://developers.openai.com/ko-KR/plugins/reference" title="OpenAI MCP meta" description="openai 에서 제공하는 meta 예시" %}

### Tool Parameter deserialization

저희도 처음에는 키워드, 정렬, 필터 같은 검색 조건을 하나의 객체로 묶어 받으려 했습니다.
일반적으로 LLM은 json을 잘 인식하기에 파라미터를 객체로 만들어서 처리하려는 시도를 할 수도 있습니다만, kotlin 환경에선 잘 작동하지 않습니다.
직렬화 관련 이슈가 이미 GitHub에 보고된 적 있으며 아직까지 정상적으로 처리되진 않은 상태이기에 만약 현 버전으로 개발한다면 파라미터를 풀어헤치는 게 좋을 수 있습니다.

```kotlin
// Bad: DTO를 통째로 파라미터로 받음
@McpTool(description = "Search with query and sort options")
fun searchByDto(
    @McpToolParam(description = "Search condition") query: Query,
): String = ""

// Good: 원시 타입 파라미터로 풀어서 받음
@McpTool(description = "Search with query and sort options")
fun searchByParameters(
    @McpToolParam(description = "Search keyword") keyword: String,
    @McpToolParam(description = "Sort fields, e.g. [\"price\", \"-createdAt\"]")
    sort: List<String>,
): String {
    val query = Query(keyword, sort)
    return ""
}

data class Query(
    val keyword: String,
    val sort: List<String>,
)
```

<div class="notice--danger" markdown="1">
이미 몇 차례 [보고](https://github.com/spring-projects/spring-ai/issues?q=is%3Aissue%20state%3Aopen%20kotlin%20deserialization)된 내용입니다.

라이브러리 개발 방향상 향후 수정될 수는 있습니다!
</div>


### Micrometer

Spring AI는 micrometer와의 통합을 지원합니다.
`@Observed` annotation을 이용해서 간결하게 Tool 호출 결과를 측정할 수 있습니다.

```kotlin
// build.gradle.kts
implementation("io.micrometer:micrometer-observation:1.16.3")
// @Observed AOP 동작에 필요
implementation("org.springframework.boot:spring-boot-starter-aop")

// McpTool
@McpTool(name = "generate_uuids", description = "Generate random UUIDs")
@Observed(name = "mcp.tool", contextualName = "generate-uuids") // 원하는 이름으로 측정
fun generateUuids(
    @McpToolParam(required = true, description = "Number of UUIDs to generate")
    count: Int,
): McpSchema.CallToolResult =
    mcpSuccess(UuidToolResponse(List(count) { UUID.randomUUID().toString() }))
```

datadog에서 확인한 예시
![micrometer](/assets/img/20260402/micrometer.png){: .align-center}

### 다양한 Vendor를 지원하기 위한 방법
저희는 처음부터 여러 클라이언트를 고려해야 했습니다.
MCP는 범용으로 사용되어야 하지만 클라이언트별로 다른 구성을 해야 할 경우가 생길 수도 있습니다.
만약 ChatGPT용 MCP와 Claude용 MCP를 내부적으로는 동일한 Tool을 사용하지만 다른 진입점을 가지려면 어떻게 해야 할까요?

properties에서 선언하는 방법은 하나의 endpoint만 지원합니다.

```yaml
spring:
  ai:
    mcp:
      server:
        protocol: stateless
        streamable-http:
          mcp-endpoint: /mcp
```

이럴 때는 transport bean을 직접 구성해서 문제를 해결할 수 있습니다.

```kotlin

@Component
class GenerateUuidTool(private val jsonMapper: McpJsonMapper) {

    val spec: McpStatelessServerFeatures.SyncToolSpecification =
        McpStatelessServerFeatures.SyncToolSpecification.builder()
            .tool(
                McpSchema.Tool.builder()
                    .name("generate_uuids")
                    .description("Generate random UUIDs")
                    .inputSchema(
                        jsonMapper,
                        """
                        {
                          "type": "object",
                          "properties": {
                            "count": {
                              "type": "integer",
                              "description": "Number of UUIDs to generate"
                            }
                          },
                          "required": ["count"]
                        }
                        """.trimIndent(),
                    )
                    .build(),
            )
            .callHandler { _, request ->
                val count = (request.arguments()["count"] as Number).toInt()
                // _meta 접근
                val requestId = request.meta()?.get("requestId") ?: "unknown"

                logger.info(
                    "[generate_uuids] requestId={} count={}",
                    requestId, count,
                )

                McpSchema.CallToolResult.builder()
                    .addTextContent(
                        List(count) { UUID.randomUUID() }.joinToString("\n")
                    )
                    .build()
            }
            .build()
}

@Configuration
class MultiMcpEndpointConfiguration(
    private val jsonMapper: McpJsonMapper,
    private val generateUuidTool: GenerateUuidTool,
) {

    // Transport
    @Bean
    fun gptTransport() = statelessTransport("/mcp/gpt")

    @Bean
    fun claudeTransport() = statelessTransport("/mcp/claude")

    // Server
    @Bean
    fun gptServer(
        @Qualifier("gptTransport") transport: WebMvcStatelessServerTransport,
    ) =
        statelessServer(transport, "gpt-mcp", generateUuidTool.spec)

    @Bean
    fun claudeServer(
        @Qualifier("claudeTransport") transport: WebMvcStatelessServerTransport,
    ) =
        statelessServer(transport, "claude-mcp", generateUuidTool.spec)


    // Router 
    @Bean
    fun mcpRouterFunction(
        @Qualifier("gptTransport") gpt: WebMvcStatelessServerTransport,
        @Qualifier("claudeTransport") claude: WebMvcStatelessServerTransport,
    ): RouterFunction<ServerResponse> =
        gpt.routerFunction
            .and(claude.routerFunction)

    private fun statelessTransport(endpoint: String): WebMvcStatelessServerTransport =
        WebMvcStatelessServerTransport.builder()
            .jsonMapper(jsonMapper)
            .messageEndpoint(endpoint)
            .build()

    private fun statelessServer(
        transport: WebMvcStatelessServerTransport,
        name: String,
        vararg tools: McpStatelessServerFeatures.SyncToolSpecification,
    ): McpStatelessSyncServer =
        McpServer.sync(transport)
            .serverInfo(name, "1.0.0")
            .capabilities(McpSchema.ServerCapabilities.builder().tools(true).build())
            .tools(tools.toList())
            .build()
}
```

route를 여러 개 등록하여 진입점을 분리할 수 있습니다. 이때 server 객체에 등록할 Tool을 지정하여 각 엔드포인트별 지원하는 Tool을 조정합니다.
아래는 엔드포인트마다 다른 Tool 조합을 등록한 예시입니다.

```mermaid
flowchart LR
    GPT[ChatGPT] --> GS["/mcp/gpt<br/>gpt-mcp"]
    Claude[Claude] --> CS["/mcp/claude<br/>claude-mcp"]

    subgraph Tools
        T1[search_products]
        T2[get_reviews]
        T3[generate_uuids]
    end

    GS --> T1
    GS --> T2
    CS --> T1
    CS --> T3
```

## MCP Debug
작성된 MCP는 스펙에 맞춰 호출하면서 테스트해 볼 수 있습니다.

```bash
curl --location 'https://mcp.deepwiki.com/mcp' \
 --header 'Accept: application/json, text/event-stream' \
 --header 'Content-Type: application/json' \
 --data '{
 "jsonrpc": "2.0",
 "id": "2",
 "method": "tools/list"
}'
```
단순한 json 기반의 REST API 가 아니라 Accept 헤더에 text/event-stream을 포함해야 하며 json-rpc 문법에 따라 호출해야 합니다.

### MCP Inspector

MCP Inspector를 사용하면 이런 번거로움을 겪지 않아도 됩니다.
{% include link-card.html url="https://modelcontextprotocol.io/docs/2026-07-28/tools/inspector" title="MCP Inspector" %}


### Postman

최신 버전의 postman에선 MCP 프로토콜을 손쉽게 호출해 볼 수 있습니다.
![postman](/assets/img/20260402/postman.png){: .align-center}

## 운영 후기 ...

배포 후 몇 개월간 운영하면서 경험했던 이슈를 간단하게 정리합니다.

### isError 필드를 함부로 사용하지 말 것

MCP 응답을 반환할 때 보통 [CallToolResult](https://javadoc.io/doc/io.modelcontextprotocol.sdk/mcp-core/latest/io/modelcontextprotocol/modern/McpSchema.CallToolResult.html)를 사용하곤 합니다.
해당 객체에는 `isError` 필드가 있는데요.
단순히 예외 처리 용도로 내부 시스템 장애까지 `isError`로 내려줬더니, LLM이 해당 툴 자체에 장애가 있다고 판단해 이후 호출을 피하는 문제가 있었습니다.

```kotlin
@McpTool
fun mcpTest(code: Int): CallToolResult {
    return if (code == 0) {
        CallToolResult.builder()
            .addTextContent("파라미터가 올바르지 않습니다.")
            .isError(true)
            .build()
    } else {
        CallToolResult.builder()
            .addTextContent(UUID.randomUUID().toString())
            .build()
    }
}
```
(좋은 예시는 아닌 것 같지만...)

파라미터 오류처럼 LLM이 보고 고칠 수 있는 경우에는 `isError`로 이유를 알려주는 게 맞습니다.
다만 내부 장애는 모니터링으로 따로 인지하고, LLM에게는 빈 결과를 내려주는 쪽이 운영에서는 더 안정적이었습니다.

### MCP 버전을 잘 추적할 것

MCP는 아직 계속 발전 중에 있습니다. 신규 스펙이 발표되며 그에 따른 지원을 하지 않을 경우 문제가 발생할 수도 있습니다.

{% include figure image_path="/assets/img/20260402/mcp_versions.png" alt="versions" class="align-center"
   caption="[MCP Spec Github](https://github.com/modelcontextprotocol/modelcontextprotocol/releases)" %}

[2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/changelog)에서 발생한 주요 변경점들을 확인할 수 있습니다.
꾸준히 챙기는 게 좋아 보입니다.

### 테스트 기준을 잘 세울 것 

LLM의 응답은 확률론적입니다. 최초 호출 시 원하는 형태의 파라미터를 의도에 맞게 호출한다 하여도 다음번 호출 시에는 실패할 수도 있습니다. 
따라서 테스트 시에는 `N회 호출 시 몇 회 성공이면 통과` 등의 특이한 기준으로 테스트를 진행했습니다.

세션의 유무 또한 고려해야 합니다. LLM은 학습을 하진 않지만 메모리 기능을 통해 사용자의 특성이나 지난번 호출을 기억하여 흉내 내는 경우가 있었습니다. 
품질 테스트 시 초기에는 개인 계정을 이용하였으나 이러한 문제점을 파악한 이후 [OpenAI API](https://developers.openai.com/ko-KR/api/docs/quickstart) 방식으로 호출하는 식으로 변경하였습니다. 

때로는 버전에 따른 차이도 크게 작동했습니다. 제가 작업했을 당시에는 GPT-5.4를 기준으로 하였는데 배포 시점에는 GPT-5.5가 배포됐습니다.
동일한 테스트 세트를 모델만 변경해서 호출했을 때 별다른 수정 없이도 정답률에 많은 향상이 있었는데요.
OpenAI도 모델 버전별로 평가 결과를 공개하고 있어 참고할 만합니다.

{% include figure image_path="/assets/img/20260402/versions.png" alt="versions" class="align-center"
   caption="출처: [OpenAI GPT-5.5 Deployment Safety](https://deploymentsafety.openai.com/gpt-5-5/evaluations-with-challenging-prompts/tbl-1)" %}

이러한 경험을 바탕으로 API를 버전으로 관리하듯 모델을 버전으로 생각하여 특정 모델에 대한 지원 및 deprecated를 고민하게 되었습니다.


### 추가로...
이 프로젝트를 진행하며 PM과 개발자가 서로 다른 시각에서 함께 고민했던 과정은 올리브영 테크블로그에도 정리했습니다. 관심 있으신 분들은 함께 읽어보셔도 좋을 것 같습니다.

{% include link-card.html url="https://oliveyoung.tech/2026-08-28/search-mcp/" title="프롬프트를 쓰는 PM과 AI를 이해시키려는 개발자" description="서로 다른 시각에서 함께 만들어간 올리브영의 MCP 개발기" %}
