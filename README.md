# miinii

CPU(사용량·온도), RAM, SSD, 네트워크를 테두리 하나에 모아 보여 주는 macOS 메뉴 막대 앱.

## 빌드와 실행

    scripts/build-app.sh      # dist/miinii.app (MAC_SIGN_ID로 서명 인증서 지정)
    open dist/miinii.app
    swift test

메뉴의 Layout에서 배치를 고른다. 2행 배치의 높이는 가장 낮은 메뉴 막대에 맞춰 정해진다.

| 배치 | 모양 |
| --- | --- |
| `row` | 한 줄, 아이콘과 값 |
| `grid` (기본) | 한 열에 두 값, 값마다 작은 아이콘 |
| `meters` | 한 열에 두 값, 아이콘 대신 세로 미터 |
| `captions` | 이름 아래에 값 |

메뉴에서 항목별 표시 여부와 갱신 주기를 바꾼다.

## 확인용 실행

    miinii --print            # 지금 읽은 값
    miinii --render out.png   # 예시 값으로 그린 모습 (--style, --bar로 배치와 막대 높이)

## 값의 기준

- CPU 온도: SMC의 `TCMz`(CPU에서 가장 뜨거운 지점). 없으면 `Tp*`·`Te*` 중 유효한 값의 최댓값.
- RAM: 앱 + wired + 압축 메모리. 활성 상태 보기의 "사용된 메모리"와 같은 계산.
- SSD: Finder와 같은 기준. 시스템이 비울 수 있는 공간은 여유 공간으로 센다.
- 네트워크: 물리 인터페이스(`en*`)의 합. 단위는 bps(K/M/G, 1000 단위).

## 팬 제어

팬을 macOS의 기본 제어보다 **더 세게** 돌릴 때 쓴다. 조용해야 할 때는 팬을 늦추기보다 부하를 줄이는 쪽이 맞다.
팬이 있는 Mac에서 메뉴의 Fans로 단계를 고른다. Automatic은 macOS에 맡기고, 나머지는 팬의 최소–최대 RPM 사이의 비율이다.

SMC 쓰기에는 root가 필요해서, 앱과 별도로 `miinii-fand`를 LaunchDaemon으로 설치한다. 없으면 RPM만 보인다.
Fans 메뉴의 Install Fan Helper…에서 관리자 암호를 넣으면 설치된다. 업데이트와 제거도 같은 메뉴에 있다.
앱을 지우기 전에 Uninstall Fan Helper…로 먼저 제거한다. 다른 팬 제어 프로그램과 함께 쓰지 않는다.

터미널에서는 다음으로 같은 일을 한다.

    scripts/install-fand.sh               # 빌드해서 설치하거나 교체
    scripts/install-fand.sh --uninstall

그래도 뜨거워지면 어떻게 할지 메뉴에서 고른다.

- When Hot: Full Speed (기본): 최대로 올리고, 식으면 고른 단계로 돌아온다. 더 높은 한계를 넘으면 macOS에 돌려준다.
- When Hot: Give Back to macOS: 바로 macOS에 돌려준다.

M1–M4에서는 macOS가 팬을 놓게 하는 SMC 키(`Ftst`)를 먼저 켜야 하고, 놓을 때까지 몇 초 걸린다. 이 키가 켜져 있는
동안 macOS는 온도를 관리하지 않고, 잡고 있던 프로세스가 죽어도 팬은 그대로 고정된다. 그래서 helper는 다음 경우에 팬을 돌려준다.

- 앱이 갱신을 멈출 때, Automatic을 고르거나 앱이 끝날 때
- 온도가 한계를 넘거나 읽히지 않을 때
- 잠자기 직전, helper가 끝날 때. 강제로 종료되면 launchd가 다시 띄운 helper가 시작하면서 돌려준다
- macOS가 팬을 가져가거나 목표 RPM이 먹지 않을 때

## 구조

| 파일 | 역할 |
| --- | --- |
| `SMCKit` | SMC 읽기와 쓰기 |
| `FanControl` | 팬 제어 상태 기계, helper와의 통신 |
| `miinii-fand` | root로 도는 팬 helper |
| `Sampler.swift` | 값 읽기 |
| `Readings.swift` | 값을 표시할 글자로 변환 |
| `Drawing.swift` | 테두리와 아이콘 그리기 |
| `FanClient.swift` | helper에 요청하고 갱신 |
| `HelperInstaller.swift` | 앱에 든 helper의 설치와 제거 |
| `scripts/fand-root.sh` | 설치 중 root로 도는 부분. 메뉴와 터미널이 함께 쓴다 |
| `App.swift` | status item, 메뉴, 타이머 |

status item은 이미지가 바뀔 때마다 AppKit이 다시 그리는 비용이 크다. 그래서 표시할 글자가 같으면
이미지를 바꾸지 않고, 화면이 꺼지면 타이머를 멈춘다.
