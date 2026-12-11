# textstats

Маленькая утилита на C: считает строки, слова, байты и длину самой длинной строки.

```sh
make                         # собрать build/textstats
make test                    # unit-тесты + golden-тест (сеть не нужна)
./build/textstats FILE...    # без аргументов читает stdin
```

`make fetch-dict` — необязательный шаг с сетью: скачивает словарь с лабораторного
HTTP-сервиса (`LAB_DATA_URL`, по умолчанию `http://data.lab.test:8081/dict.txt`)
и печатает его статистику.
