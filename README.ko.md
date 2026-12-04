# miinii

[English](README.md) · 한국어

CPU 사용량과 온도, 메모리, SSD, 네트워크를 macOS 메뉴 막대의 **작은 테두리 하나**에 모아 보여 주는 앱. 메뉴 막대에 자리가
부족한 화면을 위해 만들었다. 팬을 더 세게 돌리거나 화면을 켜 둘 수도 있다.

<img src="docs/grid.png" width="268" alt="아이콘이 있는 2행 배치: CPU와 온도, 메모리와 SSD, 네트워크 업과 다운">

- **좁다.** 한 열에 두 값을 넣고, 메뉴 막대의 높이에 맞춘다.
- **가볍다.** 외부 의존성이 없고, 표시할 내용이 바뀔 때만 다시 그린다.
- **권한이 없다.** 앱에는 권한이 필요 없다. 팬을 조절할 때만 root로 도는 helper가 필요하고, 직접 설치를 골라야 설치된다.

Apple silicon 전용이다.

## 설치

쓰는 Mac에서 빌드한다. Xcode나 command line tools가 필요하다.

    git clone https://github.com/joonhoekim/miinii.git
    miinii/scripts/install.sh

소스를 남기지 않으려면

    curl -fsSL https://raw.githubusercontent.com/joonhoekim/miinii/main/scripts/install.sh | sh

`~/Applications`에 설치한다. `APPS`로 바꿀 수 있다. 업데이트는 같은 명령을 다시 실행한다. `install.sh --uninstall`은 앱과 팬
helper를 함께 지운다.

처음 켤 때 로그인할 때 열지 한 번 묻는다. 메뉴의 Open at Login에서 언제든 바꿀 수 있다.

## 배치

메뉴의 Layout에서 고른다. 표시할 항목과 갱신 주기도 같은 메뉴에 있다.

| | |
| --- | --- |
| Two Rows, Icons (기본) | <img src="docs/grid.png" width="268" alt=""> |
| Two Rows, Meters | <img src="docs/meters.png" width="238" alt=""> |
| Two Rows, Captions | <img src="docs/captions.png" width="350" alt=""> |
| One Row | <img src="docs/row.png" width="410" alt=""> |

메뉴 막대에 자리가 모자라면 macOS가 아이템을 숨긴다. 항목을 줄이거나 더 좁은 배치를 고른다.
숨겨져 있을 때는 앱을 다시 열면 메뉴가 있는 창이 나온다.

## 값의 기준

- **CPU 온도**: CPU에서 가장 뜨거운 지점(SMC의 `TCMz`). 없는 칩에서는 코어 센서의 최댓값. 코어 평균보다 한참 높고 많이
  튄다. macOS는 이 값이 높은 채로 한동안 두었다가 팬을 올린다.
- **메모리**: 앱 + wired + 압축. 활성 상태 보기의 "사용된 메모리"와 같은 계산.
- **SSD**: Finder와 같은 기준. 시스템이 비울 수 있는 공간은 여유 공간으로 센다.
- **네트워크**: 물리 인터페이스(`en*`)의 합. 단위는 bps.

## 화면 켜 두기

메뉴의 Keep Screen On을 고르면 사용하지 않는 동안에도 화면이 꺼지지 않는다. 1시간, 3시간, 직접 넣은 분 수만큼, 또는 끌 때까지
켜 둘 수 있다. 그동안 Mac은 저절로 잠들지 않고, 화면이 꺼지지 않으므로 화면이 꺼져서 잠기는 일도 없다. 직접 잠그거나
잠자기를 고르거나 뚜껑을 닫으면 전과 같이 된다.

켜져 있는 동안은 아이템 끝에 커피잔이 보인다. miinii가 어떻게 끝나든 끝나면 함께 꺼진다. 권한은 필요 없다.

## 팬

팬을 macOS의 기본 제어보다 **더 세게** 돌릴 때 쓴다. 조용해야 할 때는 팬을 늦추기보다 부하를 줄이는 쪽이 맞다.

> [!WARNING]
> 공개되지 않은 SMC 키를 쓰므로 macOS 업데이트로 바뀔 수 있다. helper가 팬을 잡고 있는 동안 **macOS는 온도를 관리하지
> 않는다.** 아무 보증이 없다([라이선스](LICENSE)). 다른 팬 제어 프로그램과 함께 쓰지 않는다.

Fans › Install Fan Helper…에서 관리자 암호를 넣으면 설치된다. 업데이트와 제거도 같은 메뉴에 있다. 앱을 지우기 전에 helper를
먼저 제거한다. 터미널에서는 다음과 같다.

    scripts/install-fand.sh               # 빌드해서 설치하거나 교체
    scripts/install-fand.sh --uninstall

Automatic은 macOS에 맡긴다. 나머지는 커브를 따르거나 고정 속도로 돈다. 비율은 팬의 최소–최대 속도 사이의 비율이다.

### 커브

CPU 온도마다 속도를 정한다. 점 사이는 직선이나 계단이다. 첫 점보다 낮으면 팬을 macOS에 맡기고, 식은 뒤 얼마가 지나면
돌려주므로 팬이 멈출 수 있다. 순간적으로 튀는 온도는 완만하게 만들고, 내릴 때는 올릴 때보다 천천히 내린다. 커브 세 개가 들어
있고, Edit Curves…에서 고치고 복사하고 이름을 바꾸고 지운다.

최대 속도로 끝나는 커브는 뜨겁다고 팬을 **돌려주지 않는다.** 돌려주면 느려지기만 한다. 최대보다 낮게 끝나는 커브는 사용자의
책임이다. 너무 뜨거워질 때까지 따르고, 그때는 고정 속도처럼 macOS에 돌려준다.

### 다시 켤 때

앱은 마지막에 고른 커브나 속도를 이어서 쓴다. Mac을 재시동해도 같다. 앱을 끄면 팬은 macOS에 돌려주고, 선택은 Automatic을
고를 때만 지운다.

### 고정 속도

Raised, Strong, Full이나 직접 정한 비율이다. 그래도 뜨거워지면 어떻게 할지 고를 수 있다.

- **When Hot: Full Speed** (기본): 최대로 올리고, 식으면 고른 단계로 돌아온다. 더 높은 한계를 넘으면 macOS에 돌려준다.
- **When Hot: Give Back to macOS**: 바로 돌려준다.
- **When Hot: Keep the Speed**: 고른 속도를 유지하다가 더 높은 한계를 넘으면 macOS에 돌려준다.

**Give Back to macOS When Too Hot**은 처음에 켜져 있다. 확인을 거쳐 끄면 더 높은 한계가 없어진다. 최대보다 낮게 끝나는 커브,
Full Speed, Keep the Speed는 아무리 뜨거워도 팬을 잡고 있고, macOS는 온도를 관리하지 않는다. Give Back to macOS는 그래도
돌려준다.

팬을 넘겨받는 데 몇 초가 걸릴 수 있고, 그동안 팬은 느리게 돌거나 멈춰 있다. 무거운 작업을 시작하기 전에 켠다.

### 팬을 돌려주는 경우

많은 칩에서는 macOS가 팬을 놓게 하는 키(`Ftst`)를 먼저 켜야 한다. 그 상태에서 팬을 잡은 프로세스가 죽으면 팬은 그대로
고정된다. 그래서 helper는 다음 경우에 팬을 돌려준다.

- 앱이 요청을 갱신하지 않거나, 끝나거나, 비정상 종료했을 때
- 고정 속도나 최대보다 낮게 끝나는 커브에서 너무 뜨거울 때(이것을 끄지 않았다면), 온도를 읽지 못할 때
- 온도가 커브의 첫 점보다 한동안 충분히 낮거나, 팬이 커브가 정한 속도에 이르지 못할 때
- 잠자기 직전, helper가 끝날 때. 강제로 종료되면 launchd가 다시 띄우고, 시작하면서 가장 먼저 돌려준다
- macOS가 팬을 가져가거나 지정한 속도가 먹지 않을 때

쓴 값을 다시 읽어 확인해야 돌려준 것으로 본다. helper는 root와 콘솔 사용자에게서 몇 가지 요청만 받는다. 범위 안의 비율,
그리고 올라가기만 하는 커브다. 속도나 키는 받지 않는다.

## 개발

    swift test              # root가 필요 없고 팬을 건드리지 않는다
    scripts/coverage.sh
    miinii --print          # 지금 읽은 값
    miinii --render out.png # 그린 모습 (--style, --bar, --awake)

| | |
| --- | --- |
| `SMCKit` | SMC 읽기와 쓰기 |
| `FanControl` | 팬을 잡고 돌려주는 조건, helper의 프로토콜 |
| `miinii-fand` | root로 도는 helper |
| `MiiniiUI` | 값 읽기, 그리기, 메뉴, helper 설치 |
| `scripts/fand-root.sh` | 설치 중 root로 도는 부분. 메뉴와 터미널이 함께 쓴다 |

고칠 때의 규칙은 [AGENTS.md](AGENTS.md)에 있다.

## 감사

- [Stats](https://github.com/exelban/stats) (Serhiy Mytrovtsiy): miinii의 출발점이고, Apple silicon에서 팬을 제어하는 방법을
  소스에서 배웠다.
- [macos-smc-fan](https://github.com/agoodkind/macos-smc-fan) (Alex Goodkind): `Ftst`와 macOS가 팬을 잡고 있는 방식에 대한 연구.
- [fanctl](https://github.com/itswl/fanctl), [FanShift](https://github.com/KrisWonka/FanShift): 쓴 값을 다시 읽는 것, lease,
  잠자기에 대한 설명이 팬을 돌려주는 방식에 도움이 되었다.

## 라이선스

[MIT](LICENSE)
