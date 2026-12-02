---
title: "검색 플랫폼 개발 경험기 (2025.07.01)"
excerpt: "입사 후 첫 프로젝트인 검색 플랫폼을 설계 및 개발했던 내용을 정리해봅니다."
categories:
 - dev_log

---

제가 입사했을 때 회사는 빠르게 성장하고 있었고, 외주로 제공하던 검색 기능을 내재화한 뒤 고도화를 진행하고 있었습니다.
저는 첫 프로젝트로 여러 팀이 사용하는 검색 기능을 API 형태로 제공하는 검색 플랫폼을 설계하고 개발했습니다.

## 도메인 팀과 검색 팀의 간극

검색은 전문성이 필요한 영역이라, 사내에서 검색 기능이 필요한 팀은 직접 구현하는 대신 검색 팀에 API 개발을 요청하곤 했습니다. 하지만 좋은 검색 결과는 사용자의 검색 의도와 적재되는 데이터의 특성을 이해해야 만들 수 있습니다.

그 지식은 도메인 팀에 있었고, 검색에 대한 지식은 검색 팀에 있었습니다.
검색 팀은 도메인을 잘 몰랐고 도메인 팀은 검색을 잘 몰랐기 때문에, 요청 하나를 처리할 때마다 서로의 이해를 맞추는 데 많은 비용이 들었습니다.

어려움은 단순히 쿼리를 만드는 데만 있지 않았습니다. 해당 팀에서 원하는 데이터의 형태를 정해야 했고, 그에 따른 제약과 성능도 고려해야 했습니다.

## 셀프서비스 검색 API를 위한 후보들

저는 아래 원칙을 가지고 사용할 수 있는 API를 고민했습니다.

- Elasticsearch 같은 전문 검색엔진에 대한 지식 없이도 사용할 수 있을 것
- 검색 팀은 도메인 지식 없이도 요청을 처리할 수 있을 것
- 도메인 팀이 검색 팀을 거치지 않고 자유롭게 질의를 바꿀 수 있을 것

### REST API

가장 단순한 방법입니다. Request body에 필요한 필드를 정의하고, 각 필드에 대응하는 검색 규칙을 서버에서 구현하는 방식입니다.

```json
{
    "query": "",
    "sortCodes": []
}
```

하지만 이 방식은 세 번째 원칙을 지키지 못합니다.
새로운 필터나 정렬이 필요할 때마다 필드를 추가하고 그 규칙을 검색 팀이 구현해야 하기 때문입니다.
팀마다 다른 필드와 규칙이 쌓이면서 API의 일관성도 무너지게 됩니다.

### Search template

Elasticsearch는 [search template](https://www.elastic.co/docs/solutions/search/search-templates)이라는 기능을 제공합니다. Mustache 문법으로 작성한 쿼리 템플릿을 미리 저장해 두고, 검색할 때는 변수 값만 넣어 실행하는 방식입니다.

```json
PUT _scripts/my-search-template

{
  "script": {
    "lang": "mustache",
    "source": {
      "query": {
        "match": {
          "message": "{{query_string}}"
        }
      },
      "from": "{{from}}",
      "size": "{{size}}"
    }
  }
}
```

도메인 팀은 변수만 넘기면 되므로 검색엔진에 대한 지식이 없어도 사용할 수 있습니다.
하지만 쿼리의 구조는 템플릿에 고정되어 있어서, 질의를 바꾸려면 여전히 검색 팀에 템플릿 수정을 요청해야 합니다.
또한 템플릿을 만드는 검색 팀이 각 서비스의 특성을 이해해야 한다는 문제도 그대로 남습니다.

### Elasticsearch SQL plugin

Elasticsearch는 [SQL plugin](https://www.elastic.co/elasticsearch/sql)도 제공합니다. 개발자에게 익숙한 SQL로 질의할 수 있으니 세 가지 원칙을 모두 만족할 수 있을 거라 생각했습니다. 하지만 깊게 확인하다 보니 [몇 가지 치명적인 제약사항](https://www.elastic.co/docs/reference/query-languages/sql/sql-limitations)이 있었습니다.

- 배열 필드 미지원
- normalizer를 쓴 keyword 필드 미지원
- function_score 사용 불가

도메인 팀이 쓰기에는 기능이 부족했고, 특정 검색엔진의 기능에 종속된다는 문제도 있었습니다.

## JSON 기반 SQL-like DSL

앞의 원칙을 만족하면서, 실제로 DSL을 설계할 때는 다음 세 가지를 지키려 했습니다.

1. 개발자에게 친화적이며 논리적으로 구성할 수 있을 것
2. 검색엔진의 기술 스택이 바뀌어도 유연하게 동작할 것
3. 보안이나 성능 이슈가 생겼을 때 즉시 대응할 수 있을 것

먼저 각 서비스가 별다른 수고 없이 붙일 수 있도록 REST API로 접근하게 하고, payload에는 SQL 비슷한 문법을 쓰도록 했습니다.

서비스 특성상 보안이나 성능 때문에 제한이 필요한 경우에는 controller 단의 validator에서 막았습니다(특정 필드 조회 제한, 최대 조회 건수 제한 등).

인증과 인가는 HTTP 헤더에 담긴 서비스별 발급 키로 처리했고, 키별 호출량을 집계해 시간 기반 처리율 제한(rate limiting)을 적용했습니다.

### SQL parser 검토

SQL을 직접 해석해 Elasticsearch 쿼리로 변환하려면 먼저 SQL parser가 필요했습니다. [JSqlParser](https://github.com/JSQLParser/JSqlParser) 같은 라이브러리도 검토했지만, 이 역시 해결되지 않는 문제가 있었습니다.

- Elasticsearch와 SQL은 문법이 일대일로 대응하지 않습니다. match와 term은 SQL의 어떤 키워드에 대응시켜야 할까요?
- 표준 SQL에 없는 함수가 필요하다면 어떻게 구현할까요?
- 문법상으로는 맞지만 검색 플랫폼에서 지원하지 않는 구문은 어떻게 처리해야 할까요?

### DSL 설계

이런 이유로 parser와 translator를 모두 직접 구현했습니다. 입력받은 질의는 parser를 거쳐 플랫폼 내부의 translator에서 각 검색엔진에 맞는 쿼리로 변환됩니다. 엔진이 바뀌더라도 translator만 교체하면 되도록 한 것입니다. 저는 이 문법에 **JSON 기반 SQL-like DSL**이라는 이름을 붙였습니다.

```json
{
    "query": "userId GT 10",
    "boost": [
        {
            "query": "userName EQ 'hamin'",
            "boost": 2.0
        }
    ],
    "attribute": "userName",
    "sort": [
        { "_score": "desc" },
        { "userId": "desc" }
    ]
}
```

- `query`: 검색 조건을 작성합니다. SQL의 WHERE절에 해당합니다. 표준 SQL의 `=` 대신 `EQ` 같은 연산자를 쓰는 이유는, 앞서 말한 match/term처럼 SQL에 없는 검색 의미를 표현하기 위해서입니다.
- `boost`: 특정 조건에 일치하는 문서에 가중치를 줍니다. 통일성을 위해 `query`와 같은 문법을 사용하도록 했고, 내부적으로는 [function_score](https://www.elastic.co/docs/reference/query-languages/query-dsl/query-dsl-function-score-query)로 변환합니다.
- `attribute`: 응답에 포함할 필드를 지정합니다. SQL의 SELECT절에 해당합니다.
- `sort`: 정렬 기준을 지정합니다. SQL의 ORDER BY절에 해당합니다. `_score`를 먼저 두면 점수순으로 정렬하고, 점수가 같을 때 다음 기준을 따릅니다.

이를 통해 도메인 팀은 검색 팀을 거치지 않고 직접 쿼리를 구성하고, 검색 품질도 스스로 개선할 수 있을 것이라 기대했습니다.

## Architecture

<img src="{{site.baseurl}}/assets/img/20250701/architecture.png">

전형적인 검색 시스템 아키텍처로 보이지만, 데이터를 색인하는 방식에서 차이가 있습니다.
검색 팀은 도메인 지식 없이도 데이터를 검색엔진에 맞는 형태로 설정할 수 있어야 했습니다.

도메인 팀이 데이터 스키마를 정의하고, 검색 팀은 그 스키마를 엔진에 맞게 변환하는 구조로 풀었습니다.
처음에는 증분 색인을 Kafka로 개발할 계획이라 [`Avro schema`](https://avro.apache.org/docs/1.11.1/specification/)로 스키마를 정의하려 했습니다.
그런데 Avro는 주로 Kafka 생태계와 함께 쓰이는 바이너리 직렬화 포맷이라 JSON으로 주고받는 실제 API 페이로드와 맞지 않았고, 결국 REST API에서 널리 쓰는 JSON을 그대로 쓰면서 `JSON Schema`로 팀 간 규약을 정했습니다. 이 스키마는 직접 구성한 Schema Registry에 저장해 두고, Search API와 Batch가 데이터를 받을 때 유효성 검사에 사용합니다.

증분 색인은 각 서비스가 메시지 큐에 직접 발행하는 대신 HTTP API로 받습니다. 여러 서비스가 함께 쓰는 플랫폼에서 큐를 그대로 열어두면 보안 관리와 배압(backpressure) 조절이 어려워질 거라고 봤습니다.

Search API는 요청을 받으면 서비스별 발급 키로 인증하고, 페이로드가 JSON Schema 규약에 맞는지 검증한 뒤 내부 Kafka에 넣습니다. 검색엔진 반영은 consumer가 Kafka에서 메시지를 꺼내 처리하기 때문에, consumer의 처리 속도로 배압을 조절할 수 있었습니다.

### JSON Schema

JSON Schema는 JSON 데이터의 구조를 정의하고, 데이터가 그 구조를 따르는지 검증할 수 있는 스펙입니다.

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "type": "object",
  "properties": {
    "documentId": { "type": "string" },
    "updatedAt":  { "type": "integer" },
    "userId":     { "type": "integer" },
    "userName":   { "type": "string", "maxLength": 50 }
  },
  "required": ["documentId", "updatedAt", "userId", "userName"],
  "additionalProperties": false
}
```

저는 스키마를 엄격하게 고정했습니다. 모든 필드를 `required`로 지정하고 `additionalProperties`를 `false`로 두어, 필드가 빠졌거나 정의되지 않은 필드가 들어간 데이터는 받지 않도록 했습니다. 검색 API가 응답으로 돌려주는 필드가 항상 스키마와 같도록 보장하기 위해서입니다.

그리고 어떤 스키마든 `documentId`와 `updatedAt`은 반드시 포함하도록 강제했습니다. `documentId`는 도메인 팀이 유니크한 값으로 정해야 하고, 그대로 검색엔진의 문서 ID가 됩니다. 같은 데이터가 여러 번 들어와도 같은 문서를 갱신할 뿐이라 색인이 멱등하게 유지됩니다. `updatedAt`은 뒤에서 다룰 upsert script에서 어떤 데이터가 최신인지 판단하는 데 씁니다. 도메인 팀에게 이런 규칙을 설명하기보다, 스키마에서부터 빠뜨릴 수 없게 만드는 쪽을 택했습니다.

### Parser와 Translator

<img src="{{site.baseurl}}/assets/img/20250701/parser_translator.png">

Parser는 HTTP 요청으로 들어온 DSL을 DTO로 받는 데까지만 맡고, Application의 Service가 이를 `SearchExpression`이라는 AST(abstract syntax tree)로 변환합니다. AST는 도메인 모델이라 특정 검색엔진에 대해 알지 못합니다.

```kotlin
sealed interface SearchExpression

// 조합: 다른 Expression을 묶어 트리를 만든다
data class AndExpression(
    val expressions: List<SearchExpression>
) : SearchExpression

data class OrExpression(
    val expressions: List<SearchExpression>
) : SearchExpression

data class NotExpression(
    val expression: SearchExpression
) : SearchExpression

// 조건: 연산자마다 필요한 값만 가진다
data class EqualExpression(
    val field: String,
    val value: Any
) : SearchExpression

data class GreaterThanExpression(
    val field: String,
    val value: Any
) : SearchExpression

data class BetweenExpression(
    val field: String,
    val lower: Any,
    val upper: Any
) : SearchExpression

data class InExpression(
    val field: String,
    val values: List<Any>
) : SearchExpression
```

예를 들어 `userName EQ 'hamin' AND userId GT 10`은 다음과 같은 트리가 됩니다.

```
AndExpression
 ├─ EqualExpression(field = userName, value = hamin)
 └─ GreaterThanExpression(field = userId, value = 10)
```

Application은 이 객체만 들고 다니고, 실제 쿼리로 바꾸는 일은 Infra 계층의 `Translator` 구현체가 맡습니다.
Translator 자체는 AST 노드마다 Elasticsearch 쿼리를 하나씩 대응시키는 단순한 작업이었습니다. 중요한 건 이 변환이 Infra 계층에만 있다는 점입니다. 지금은 `ElasticsearchTranslator`가 이 역할을 하고, 엔진이 바뀌면 새 구현체를 만들어 Bean만 교체하면 됩니다.

### Function score

검색에서는 정렬만큼 문서 점수도 중요합니다. 특정 조건의 문서를 위로 올리고 싶다는 요청이 많았고, 이건 앞에서 본 `boost` 필드로 처리했습니다.

Elasticsearch의 `function_score`는 기능이 많지만 전부 열어두지는 않았습니다. 특히 `script_score`는 사용자가 작성한 스크립트가 클러스터에서 그대로 실행됩니다. 여러 팀이 함께 쓰는 클러스터에서 누군가 무거운 스크립트를 넣으면 다른 팀의 검색까지 느려질 수 있어서, 필터 조건과 `weight`만 쓸 수 있게 했습니다.

`boost`에는 조건을 여러 개 넣을 수 있습니다.

```json
{
    "query": "userId GT 10",
    "boost": [
        {
            "query": "userName EQ 'hamin'",
            "boost": 2.0
        },
        {
            "query": "userId BETWEEN 100 AND 200",
            "boost": 1.5
        }
    ]
}
```

각 조건은 `query`와 똑같이 AST로 바뀐 뒤 `filter`로 들어가고, `boost` 값은 `weight`가 됩니다.

```json
{
  "query": {
    "function_score": {
      "query": {
        "range": { "userId": { "gt": 10 } }
      },
      "functions": [
        {
          "filter": { "term": { "userName": "hamin" } },
          "weight": 2.0
        },
        {
          "filter": { "range": { "userId": { "gte": 100, "lte": 200 } } },
          "weight": 1.5
        }
      ],
      "score_mode": "sum",
      "boost_mode": "sum"
    }
  }
}
```

### Upsert script

증분 색인 메시지는 Kafka를 거쳐 들어오는데, 저희는 메시지 순서를 보장하지 않았습니다. 같은 문서가 짧은 간격으로 두 번 수정되면 나중 변경이 먼저 반영되고, 뒤늦게 도착한 이전 변경이 이를 덮어쓸 수 있습니다.

그래서 문서를 바로 덮어쓰지 않고 script로 upsert했습니다. 이미 색인된 문서의 `updatedAt`과 비교해서, 들어온 데이터가 더 오래됐으면 버립니다.

```json
POST users/_update/user-1
{
  "scripted_upsert": true,
  "script": {
    "source": """
      if (ctx._source.updatedAt != null && ctx._source.updatedAt > params.doc.updatedAt) {
        ctx.op = 'none';
      } else {
        ctx._source.putAll(params.doc);
      }
    """,
    "params": {
      "doc": {
        "documentId": "user-1",
        "userId": 1,
        "userName": "hamin",
        "updatedAt": 1751328000000
      }
    }
  },
  "upsert": {}
}
```

`scripted_upsert`를 켜두면 문서가 없을 때도 빈 문서를 대상으로 script가 실행되기 때문에, 생성과 수정을 따로 나눌 필요가 없었습니다.

### Kafka replay

메시지 소비와 전체 색인 배치가 동시에 도는 경우도 있었습니다. 배치가 시작되면 flag를 세워 consumer를 멈추게 했는데, consumer가 flag를 바로 읽지 못해서 그 사이에 들어온 메시지가 누락될 수 있었습니다.

flag를 즉시 반영하게 만드는 것보다, 배치가 끝난 뒤 그 구간의 메시지를 다시 읽는 쪽이 간단하다고 판단했습니다. Kafka consumer의 `offsetsForTimes`로 배치 시작 직전 시각의 offset을 찾아서 거기서부터 다시 소비했습니다.

```kotlin
// 배치 시작 시각보다 조금 앞에서부터 다시 읽는다
val replayFrom = batchStartedAt.minus(margin).toEpochMilli()

val partitions = consumer.assignment()
val offsets = consumer.offsetsForTimes(partitions.associateWith { replayFrom })

offsets.forEach { (partition, offsetAndTimestamp) ->
    offsetAndTimestamp?.let { consumer.seek(partition, it.offset()) }
}
```

이미 반영된 메시지를 한 번 더 읽게 되지만, upsert script가 오래된 데이터를 버리기 때문에 중복 반영은 신경 쓰지 않아도 됐습니다.

## 개발 이후...

서비스가 배포된 이후 다양한 팀에서 서로 다른 데이터로 검색 기능을 개발했습니다.
검색엔진에 관한 지식이 없어도 논리 연산자를 이용해 직접 쿼리를 수정할 수 있게 되어, 러닝 커브가 낮아졌고 검색 팀을 거치지 않아도 돼서 개발 기간도 많이 줄었습니다.

다만 아쉬운 점도 있었습니다.

### 검색이 아닌 조회를 하는 사용자들

검색 서비스의 꽃은 데이터를 찾는 것을 넘어 결과의 순위를 정하는 데 있다고 생각합니다.
순위에는 서비스의 철학과 의도를 담을 수 있고, 이는 서비스와 함께 계속 바뀌어야 합니다.

하지만 대부분의 도메인 팀은 순위에는 크게 신경 쓰지 않고, 키워드가 맞는 문서를 찾는 용도로만 사용했습니다. 때로는 DB를 따로 발급받는 번거로움을 피하려고 검색엔진을 NoSQL 저장소처럼 쓰기도 했습니다.

### Feedback Loop가 존재하지 않는 상태

좋은 검색 서비스를 만들기 위해서는 일종의 feedback loop가 필요합니다.
누가 어떤 검색어를 입력했고 몇 번째 문서를 선택했는지, 어떤 검색어가 얼마나 자주 검색됐는지 같은 데이터를 모으고, 이를 바탕으로 검색 품질을 계속 개선해야 합니다.

하지만 API 구현에 집중하느라 데이터 수집과 분석까지는 하지 못했습니다.
도메인 팀이 검색 품질을 스스로 개선할 수 있으리라 기대했지만, 무엇을 개선해야 할지 판단할 근거가 없었습니다. 

## 회고

고객에게 보이는 검색 기능을 직접 만드는 대신, 도메인 팀이 만들 수 있도록 돕는 사내 플랫폼을 만드는 것은 특별한 경험이었습니다.
검색엔진이 바뀌더라도 인터페이스만으로 자연스럽게 교체할 수 있는 구조나, 순서가 보장되지 않는 메시지 속에서 데이터 정합성을 지키는 방법처럼 많은 것을 고민하며 즐겁게 작업했지만, 돌이켜 보면 아쉬움도 많이 남습니다.

이 프로젝트의 목표는 처음부터 검색 품질이 아니라, 검색 팀이 요청을 처리하는 공수를 줄이는 것이었습니다.
그 목표는 잘 달성했다고 생각합니다. 하지만 공수를 줄이는 데 집중하다 보니 순위나 feedback loop처럼 좋은 검색 서비스에 필요한 부분은 범위 밖에 있었습니다.
저는 검색 엔지니어로서 그 부분이 꼭 필요하다고 생각했지만, 프로젝트의 목표와 달라서 끝까지 챙기지 못했던 것 같습니다.

다음에 비슷한 기회가 온다면, 팀의 목표와 제 생각 사이에서 고민이 생길 때 서비스를 길게 봤을 때 어떤 선택이 더 나을지 더 깊이 따져보고 싶습니다.

<div class="notice" markdown="1">
**참고**

이 글의 내용은 보안을 위해 일부 각색했습니다.
</div>
