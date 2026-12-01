# miinii

CPU(사용량·온도), RAM, SSD, 네트워크를 테두리 하나에 모아 보여 주는 macOS 메뉴 막대 앱.

## 빌드와 실행

    scripts/build-app.sh      # dist/miinii.app (MAC_SIGN_ID로 서명 인증서 지정)
    open dist/miinii.app
    swift test

메뉴의 Layout에서 배치를 고른다. 2행 배치의 높이는 가장 낮은 메뉴 막대에 맞춰 22–28pt 사이에서 정해진다.

| 배치 | 모양 |
| --- | --- |
| `row` | 한 줄, 아이콘과 값 |
| `grid` (기본) | 한 열에 두 값, 값마다 작은 아이콘 |
| `meters` | 한 열에 두 값, 아이콘 대신 세로 미터 |
| `captions` | 이름 아래에 값 |

메뉴에서 항목별 표시 여부와 갱신 주기(1·2·5·10초, 기본 5초)를 바꾼다.

## 확인용 실행

    miinii --print            # 1초 간격으로 두 번 읽은 값
    miinii --render out.png   # 예시 값으로 그린 모습 (--style grid, --bar 38)

## 값의 기준

- CPU 온도: SMC의 `TCMz`(CPU에서 가장 뜨거운 지점). 없으면 `Tp*`·`Te*` 중 유효한 값의 최댓값.
- RAM: 앱 + wired + 압축 메모리. 활성 상태 보기의 "사용된 메모리"와 같은 계산.
- SSD: Finder와 같은 기준. 시스템이 비울 수 있는 공간은 여유 공간으로 센다. 60초마다 읽는다.
- 네트워크: 물리 인터페이스(`en*`)의 합. 단위는 bps(K/M/G, 1000 단위).

## 구조

| 파일 | 역할 |
| --- | --- |
| `Sampler.swift`, `SMC.swift` | 값 읽기 |
| `Readings.swift` | 값을 표시할 글자로 변환 |
| `Drawing.swift` | 테두리와 아이콘 그리기 |
| `App.swift` | status item, 메뉴, 타이머 |

status item은 이미지가 바뀔 때마다 AppKit이 다시 그리는 비용이 크다. 그래서 표시할 글자가 같으면
이미지를 바꾸지 않고, 화면이 꺼지면 타이머를 멈춘다.
