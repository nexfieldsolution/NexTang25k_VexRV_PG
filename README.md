# NexTang25k_VexRV_PG

Tang Primer 25K VexRiscv + litedram SDRAM 테스트

## 구성

- VexRiscv (RV32IM) @ 50MHz
- litedram SDRAM 컨트롤러 (GENSDRPHY, W9825G6KH6 x2)
- SDRAM 직접 메모리 매핑: 0x40000000 (32-bit Wishbone)
- VGA 테스트패턴 출력 (640×480 @ 60Hz)

## 시험방법

```bash
cd NexTang25k_VexRV_PG
openFPGALoader --board tangprimer25k gw_vex/impl/pnr/gw_vex.fs
```

UART `/dev/ttyUSB1` 115200 baud 로 결과 확인

## 시험결과

| 항목 | 결과 |
|------|------|
| 32MB Write  | 14.058 sec |
| 32MB Verify | 16.037 sec |

## 개선할 점

- Write/Read 시간 개선
- 64MB 전체 영역 테스트
